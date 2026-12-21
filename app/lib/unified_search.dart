/// بحث موحّد محلي عبر كل مصادر «إصغاء» القائمة: المصحف، التفسير
/// الميسر، الحديث، الأذكار، المعرفة، ودروس التجويد.
///
/// الفهرس يُبنى مرة واحدة من كائنات البيانات المحلية نفسها (لا نسخ
/// محتوى ولا نصوص مكتوبة هنا): كل مدخل يحتفظ بمرجع دقيق لموضعه
/// (`ref`) ونصه الأصلي كما في مصدره، ونص مطبّع للبحث يُحسب مرة
/// واحدة عند البناء حتى يكون كل بحث مسحًا سريعًا على نصوص جاهزة.
/// كل شيء محلي من الـassets المدمجة، بلا شبكة.
///
/// البناء الثقيل (تحليل نحو 6.5MB JSON وتطبيع كل النصوص وبناء
/// الفهرس المقلوب) يجري في isolate خلفي عبر [UnifiedSearchIndex.load]
/// حتى لا يتجمد أول فتح لشاشة البحث؛ الخيط الرئيسي يقرأ نصوص
/// الـassets الخام قراءة غير حاجبة فقط.
library;

import 'dart:typed_data' show Uint16List;

import 'package:flutter/foundation.dart' show compute, visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;

import 'adhkar.dart' as adhkar;
import 'hadith.dart' as hadith;
import 'knowledge.dart' as knowledge;
import 'quran_data.dart' as quran;
import 'tafsir.dart' as tafsir;
import 'tajweed.dart' as tajweed;
import 'i18n.dart';

/// مصدر نتيجة البحث، بترتيب أولوية العرض عند تساوي الصلة.
enum SearchSource {
  quran('القرآن الكريم'),
  tafsir('التفسير الميسر'),
  hadith('الحديث'),
  adhkar('الأذكار'),
  knowledge('المعرفة'),
  tajweed('التجويد');

  const SearchSource(this.labelAr);

  final String labelAr;

  String labelFor(AppLanguage language) => labelAr.tr(language);
}

/// نوع المطابقة، من الأقوى للأضعف (ترتيب العرض نفسه):
/// - [exact]: العبارة كاملة كما هي، أو وردت كلماتٍ تامة في العنوان/النص.
/// - [prefix]: العبارة في بداية كلمة (بحث أثناء الكتابة).
/// - [partial]: العبارة داخل كلمة، أو كلمات الاستعلام متفرقة في النص.
/// - [stem]: صيغة أخرى للكلمة نفسها بعد تجريد محافظ للواحق/السوابق
///   الشائعة ([lightArabicStem]): تعريف وجمع وضمائر، لا اشتقاق.
/// - [approximate]: لا مطابقة حرفية ولا بصيغة الكلمة أصلًا، فطابق
///   ما يقرب إملائيًا بمسافة تحرير محدودة، أو ما يشبه نطق الاستعلام
///   مطويًا صوتيًا (كتابة بالأذن/إملاء لوحة مفاتيح). تخمين موسوم
///   تقريبيًا دائمًا، لا تعرّف على الكلام؛ انظر docs/unified-search.md
///   وdocs/voice-search.md.
enum MatchKind {
  exact('مطابقة تامة'),
  prefix('بداية كلمة'),
  partial('مطابقة جزئية'),
  stem('مطابقة بصيغة الكلمة'),
  approximate('مطابقة تقريبية');

  const MatchKind(this.labelAr);

  final String labelAr;

  String labelFor(AppLanguage language) => labelAr.tr(language);
}

/// تطبيع عربي موحّد للبحث عبر كل المصادر: حذف التشكيل وعلامات الوقف
/// القرآنية والتطويل، توحيد صور الألف (آ أ إ ٱ وألفات الهمزة
/// العالية ← ا) والياء (ى ئ ی ے ← ي) والتاء المربوطة وصور الهاء
/// الفارسية/الأردية (ة ھ ہ ← ه) والهمزة على واو (ؤ ← و) والكاف
/// الفارسية (ک ← ك) — كما في بحث المصحف ([quran.normalizeArabic])
/// حتى لا يجد الاستعلام نفسه السورة هناك ويضيع هنا — فكّ رمزي
/// ﷲ وﷺ، الأرقام العربية المشرقية والفارسية إلى غربية، علامات
/// الترقيم إلى مسافات (حتى تطابق العبارة عبر فاصلة في النص)،
/// وطيّ المسافات. اللاتينية تُطوى كنقحرة أسماء السور في بحث
/// المصحف: خفض، ee←i وoo←u، ضغط تكرار الحرف (Faatiha/Rahmaan)،
/// وإسقاط h أخيرة في كلمة أطول من 3 (baqarah/fatihah)؛ يطبَّق
/// على النص والاستعلام معًا فتلتقي الصورتان.
String normalizeSearchText(String input) {
  // حلقة على وحدات UTF-16 مباشرة وطيّ المسافات أثناءها: التطبيع
  // يعمل على ملايين الحروف عند بناء الفهرس، فلا regex ولا مرور ثانٍ.
  // كل الحروف المعنية في BMP، وأزواج السوروجيت تمر كما هي.
  // التجميع في قائمة وحدات ثم fromCharCodes مرة واحدة أرخص من
  // writeCharCode لكل حرف (قياس طبقة الأداء 2026-12-19).
  // مخزن مخصص مسبقًا بطول المدخل: التطبيع لا يطيل النص إلا
  // برمزي ﷲ/ﷺ النادرين، فيكفي الطول نفسه غالبًا ويُوسَّع عند
  // الحاجة فقط. قائمة نامية لكل مدخل كانت تخصيصات متكررة
  // (قياس bm 2026-12-21).
  var buffer = Uint16List(input.length + 16);
  var count = 0;
  void put(int unit) {
    if (count == buffer.length) {
      final grown = Uint16List(buffer.length * 2 + 16)
        ..setRange(0, count, buffer);
      buffer = grown;
    }
    buffer[count++] = unit;
  }

  var pendingSpace = false;
  // حالة الكلمة اللاتينية الجارية لطيّ النقحرة أثناء البث:
  // آخر حرف لاتيني مكتوب وطول الكلمة المكتوب (حروف وأرقام).
  var prevLatin = 0;
  var latinWordLength = 0;

  // نهاية كلمة لاتينية: h أخيرة في كلمة أطول من 3 تُسقط
  // (baqarah ← baqara كما في بحث السور بالمصحف).
  void endLatinWord() {
    if (prevLatin == 0x68 && latinWordLength > 3 && count > 0) {
      count--;
    }
    prevLatin = 0;
    latinWordLength = 0;
  }

  for (final rune in input.codeUnits) {
    // التشكيل والهمزة العالية والألف الخنجرية والتطويل وعلامات
    // الوقف القرآنية.
    if ((rune >= 0x064B && rune <= 0x065F) ||
        rune == 0x0670 ||
        rune == 0x0674 ||
        rune == 0x0640 ||
        (rune >= 0x0610 && rune <= 0x061A) ||
        (rune >= 0x06D6 && rune <= 0x06ED)) {
      continue;
    }
    // مسافات وعلامات ترقيم: فواصل كلمات تُطوى لمسافة واحدة.
    if (_isWhitespace(rune) || _isPunctuation(rune)) {
      endLatinWord();
      pendingSpace = true;
      continue;
    }
    if (pendingSpace && count > 0) put(0x20);
    pendingSpace = false;
    // حرف لاتيني: طيّ النقحرة (ee←i، oo←u، ضغط التكرار).
    if ((rune >= 0x41 && rune <= 0x5A) || (rune >= 0x61 && rune <= 0x7A)) {
      final letter = rune >= 0x41 && rune <= 0x5A ? rune + 0x20 : rune;
      if (letter == prevLatin && (letter == 0x65 || letter == 0x6F)) {
        // ee/oo: الحرف المكتوب نفسه يتحول i/u بدل إضافة ثانٍ.
        final folded = letter == 0x65 ? 0x69 : 0x75;
        buffer[count - 1] = folded;
        prevLatin = folded;
      } else if (letter != prevLatin) {
        put(letter);
        prevLatin = letter;
        latinWordLength++;
      }
      continue;
    }
    if (rune >= 0x30 && rune <= 0x39) {
      // رقم داخل كلمة لاتينية يكملها (h قبله ليست أخيرة) ويقطع
      // ضغط التكرار عبره.
      put(rune);
      if (latinWordLength > 0) latinWordLength++;
      prevLatin = 0;
      continue;
    }
    endLatinWord();
    // رمزا الجلالة والصلاة على النبي كما يردان في بعض المصادر.
    if (rune == 0xFDF2) {
      'الله'.codeUnits.forEach(put);
    } else if (rune == 0xFDFA) {
      'صلي الله عليه وسلم'.codeUnits.forEach(put);
    } else if (rune >= 0x0660 && rune <= 0x0669) {
      // الأرقام العربية المشرقية والفارسية إلى غربية.
      put(0x30 + rune - 0x0660);
    } else if (rune >= 0x06F0 && rune <= 0x06F9) {
      put(0x30 + rune - 0x06F0);
    } else {
      put(switch (rune) {
        // آ أ إ ٱ وألفات الهمزة العالية ← ا
        0x0622 ||
        0x0623 ||
        0x0625 ||
        0x0671 ||
        0x0672 ||
        0x0673 ||
        0x0675 => 0x0627,
        0x0649 || 0x0626 || 0x06CC || 0x06D2 || 0x0677 => 0x064A, // ى ئ ی ے ← ي
        0x0629 || 0x06BE || 0x06C1 => 0x0647, // ة ھ ہ ← ه
        0x0624 || 0x0676 => 0x0648, // ؤ ← و
        0x06A9 => 0x0643, // ک ← ك
        _ => rune,
      });
    }
  }
  endLatinWord();
  return String.fromCharCodes(buffer, 0, count);
}

bool _isWhitespace(int rune) =>
    rune == 0x20 ||
    rune == 0x09 ||
    rune == 0x0A ||
    rune == 0x0D ||
    rune == 0x00A0 ||
    (rune >= 0x2000 && rune <= 0x200A) ||
    rune == 0x202F ||
    rune == 0x3000 ||
    rune == 0xFEFF;

bool _isPunctuation(int rune) =>
    rune == 0x060C || // ،
    rune == 0x061B || // ؛
    rune == 0x061F || // ؟
    rune == 0x06D4 ||
    (rune >= 0x21 && rune <= 0x2F) || // ! " # $ % & ' ( ) * + , - . /
    (rune >= 0x3A && rune <= 0x40) || // : ; < = > ? @
    (rune >= 0x5B && rune <= 0x60) || // [ \ ] ^ _ `
    (rune >= 0x7B && rune <= 0x7E) || // { | } ~
    rune == 0x00AB || // «
    rune == 0x00BB || // »
    (rune >= 0x2013 && rune <= 0x2014) || // – —
    (rune >= 0x2018 && rune <= 0x201D) || // ‘’ “”
    rune == 0x2026; // …

/// كلمات لا تُجرَّد أبدًا: تجريدها يخلطها بغيرها (اللهم/لهم،
/// الذين/ذين، علي/عل) أو هي أدوات/ضمائر إشارة ثابتة الصيغة.
const _protectedStems = {
  'الله',
  'اللهم',
  'الذي',
  'التي',
  'الذين',
  'اللذان',
  'اللتان',
  'هذا',
  'هذه',
  'هذان',
  'هاتان',
  'ذلك',
  'تلك',
  'اوليك',
  'علي',
  'الي',
  'لدي',
  'الان', // الآن لا تنهار على أن
  'اليس', // أليس لا تنهار على يس
  'الهه', // آلهة لا تنهار على هه
};

/// تجريد عربي خفيف محافظ لكلمة واحدة **مطبّعة** ([normalizeSearchText]):
/// لاحقة واحدة شائعة أولًا (جمع ون/ين/ات، مثنى ان بشرط أشد،
/// ضمائر ها/هم/هن/كم/كن/نا/ني، وا/تم/تن، ياء الملكية، كاف
/// المخاطب بشرط أشد) ثم السوابق الملتصقة الشائعة (ال،
/// وال/فال/بال/كال، لل، و/ف، وب/ل بشرط أشد؛ كاف الجر المفردة لا
/// تُحذف لأن كتابها تنهار على تابها)، بحد أدنى لبقاء الجذع حتى
/// لا تنهار كلمات قصيرة على غيرها. اللاحقة قبل السوابق تحمي
/// بحارها/لسانها من انهيار ب/ل الأصليتين. لا اشتقاق ولا جذور
/// ثلاثية: لا تُحذف سوابق المضارعة (ي/ت/ن/ا — يوسف/تحريم/إسلام
/// تخلط بغيرها)، ولا است/ان الاشتقاقيتان، ولا هاء التأنيث
/// (مدرسه/مدرس معنيان)، فجمع التكسير (كتب/كتاب، مدارس/مدرسه)
/// لا يطابق — حدّ مقصود لصالح عدم الخلط. كلمة غير عربية أو
/// أقصر من 4 حروف تعود كما هي. تنفيذ محلي بلا مكتبة خارجية؛
/// القواعد والحدود موثقة في docs/unified-search.md.
String lightArabicStem(String word) {
  if (word.length < 4 || _protectedStems.contains(word)) return word;
  for (final rune in word.codeUnits) {
    if (rune < 0x0621 || rune > 0x064A) return word;
  }
  // والذين/فاللهم: المحمي بعد و/ف العطف لا تُمسّ لاحقته.
  if ((word[0] == 'و' || word[0] == 'ف') &&
      _protectedStems.contains(word.substring(1))) {
    return word.substring(1);
  }
  var stem = word;
  // لاحقة واحدة، الأطول أولًا. جمع ون/ين/ات يشترط بقاء 4 حروف
  // حتى لا ينهار الدين/اليقين/الذات، و«ات» لا تُحذف بعد ياء
  // (نيات ليست ني)، و«ان» المثنى تشترط بقاء 4 حروف وغياب «ال»
  // حتى لا ينهار إنسان/الرحمن/القرآن على أنس/رحم/قر.
  for (final suffix in const [
    'ها',
    'هم',
    'هن',
    'كم',
    'كن',
    'نا',
    'ني',
    'ون',
    'ين',
    'ات',
    'وا',
    'تم',
    'تن',
  ]) {
    final minStem = (suffix == 'ون' || suffix == 'ين' || suffix == 'ات')
        ? 4
        : 3;
    // «ال» لا تُحسب من بقاء الجذع: اليقين بقاؤها يق لا اليق.
    final effectiveStem =
        stem.length - suffix.length - (stem.startsWith('ال') ? 2 : 0);
    if (effectiveStem >= minStem &&
        stem.endsWith(suffix) &&
        !(suffix == 'ات' && stem[stem.length - 3] == 'ي')) {
      stem = stem.substring(0, stem.length - suffix.length);
      break;
    }
  }
  if (stem == word &&
      stem.length >= 6 &&
      stem.endsWith('ان') &&
      !stem.startsWith('ال')) {
    stem = stem.substring(0, stem.length - 2);
  } else if (stem == word &&
      stem.endsWith('ي') &&
      (stem.length >= 5 || (stem.length == 4 && !stem.startsWith('ال')))) {
    // ياء الملكية/النسب: كتابي←كتاب، قلبي←قلب، ديني←دين.
    // ياء الحي/النبي/الصبي جذرية فلا تُحذف.
    stem = stem.substring(0, stem.length - 1);
  } else if (stem == word && stem.length >= 5 && stem.endsWith('ك')) {
    // كاف المخاطب بشرط أشد: كتابك←كتاب، وملكك تبقى.
    stem = stem.substring(0, stem.length - 1);
  }
  // السوابق، الأطول أولًا، بتمريرتين على الأكثر (وبالكتاب،
  // والحج). المركّبة مع «ال» و«ال» نفسها تشترطان بقاء حرفين
  // (الحي←حي، الحج←حج، العلم←علم) ما لم يكن الأصل محميًا
  // (والله لا تنهار على له، والذين لا على ذين).
  for (var pass = 0; pass < 2; pass++) {
    if (_protectedStems.contains(stem) || stem.length < 4) break;
    final String? stripped;
    if (stem.length >= 5 &&
        (stem.startsWith('وال') ||
            stem.startsWith('فال') ||
            stem.startsWith('بال') ||
            stem.startsWith('كال')) &&
        !_protectedStems.contains('ال${stem.substring(3)}')) {
      stripped = stem.substring(3);
    } else if (stem.length >= 4 && stem.startsWith('لل')) {
      stripped = stem.substring(2);
    } else if (stem.length >= 4 && stem.startsWith('ال')) {
      stripped = stem.substring(2);
    } else if (stem[0] == 'و' || stem[0] == 'ف') {
      // و/ف العطف: بقاء 3 حروف (وقال←قال، وكتاب←كتاب)؛ كلمات
      // تبدأ بهما أصلًا وطويلة (واجب) تنجرد أيضًا لكن باتساق
      // الطرفين، فتطابق صيغها (واجبات) لا كلمة أخرى عادة.
      stripped = stem.substring(1);
    } else if (stem.length >= 5 && (stem[0] == 'ب' || stem[0] == 'ل')) {
      // ب/ل أخطر: بحار ولسان تبدآن بهما أصلًا، فبقاء 4 حروف.
      stripped = stem.substring(1);
    } else {
      stripped = null;
    }
    if (stripped == null) break;
    stem = stripped;
  }
  return stem;
}

/// أقصى مسافة تحرير مقبولة لتصحيح إملائي لكلمة مطبّعة: صفر
/// للقصيرة (أقل من 4 حروف — خطأ فيها يغيّر الكلمة كلها) ولما
/// يحوي رقمًا (255/256 آيتان مختلفتان، لا تصحيح في الأرقام)،
/// و1 للمتوسطة، و2 للطويلة (8+) بشرط ثبات الحرف الأول
/// (القيووم على مسافة 2 من القوم/اليوم، فلا تُقبل).
int _maxFuzzyDistance(String term) {
  if (term.length < 4 || _hasDigit(term)) return 0;
  return term.length >= 8 ? 2 : 1;
}

bool _hasDigit(String word) {
  for (final rune in word.codeUnits) {
    if (rune >= 0x30 && rune <= 0x39) return true;
  }
  return false;
}

/// مسافة تحرير داميرو (تبديل حرفين متجاورين = خطأ واحد) بين
/// كلمتين مطبّعتين، مقيّدة بـ[max]: تعيد قيمة أكبر من [max] فور
/// تجاوزها دون إكمال الجدول، فمسح مرشحين كثيرين رخيص.
int _boundedEditDistance(String a, String b, int max) {
  if ((a.length - b.length).abs() > max) return max + 1;
  var prev2 = List<int>.filled(b.length + 1, 0);
  var prev = [for (var j = 0; j <= b.length; j++) j];
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
    var rowMin = cur[0];
    for (var j = 1; j <= b.length; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      var best = prev[j] + 1; // حذف
      final insert = cur[j - 1] + 1;
      if (insert < best) best = insert;
      final substitute = prev[j - 1] + cost;
      if (substitute < best) best = substitute;
      if (i > 1 &&
          j > 1 &&
          a.codeUnitAt(i - 1) == b.codeUnitAt(j - 2) &&
          a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1)) {
        final transpose = prev2[j - 2] + 1;
        if (transpose < best) best = transpose;
      }
      cur[j] = best;
      if (best < rowMin) rowMin = best;
    }
    if (rowMin > max) return max + 1;
    prev2 = prev;
    prev = cur;
  }
  return prev[b.length];
}

/// هل كلمة مطبّعة من النص تطابق كلمة بحث تقريبيًا (طيّ صوتي أو
/// مسافة تحرير محدودة)؟ لتظليل موضع المطابقة في الواجهة والمقتطف
/// حين لا تطابق حرفيًا أصلًا.
bool isApproximateWordMatch(String normalizedWord, String term) {
  if (normalizedWord.contains(term)) return true;
  final foldedWord = quran.foldNormalizedArabicForDictation(normalizedWord);
  final foldedTerm = quran.foldNormalizedArabicForDictation(term);
  if (foldedTerm.isNotEmpty && foldedWord.contains(foldedTerm)) return true;
  final max = _maxFuzzyDistance(term);
  return max > 0 &&
      (normalizedWord.length - term.length).abs() <= max &&
      _boundedEditDistance(term, normalizedWord, max) <= max;
}

/// مدخل واحد في فهرس البحث. يُبنى عادة من بيانات المصادر عبر
/// [UnifiedSearchIndex.fromData]، وبناؤه مباشرة متاح للاختبارات
/// ولإضافة مصادر لاحقة دون تغيير محرك البحث.
///
/// [ref] مرجع ثابت للتنقل إلى الموضع، بصيغ مثل:
/// `quran:2:255`، `quran:surah:2`، `tafsir:2:255`، `hadith:<id>`،
/// `hadith:category:<id>`، `adhkar:<id>`، `adhkar:category:<id>`،
/// `knowledge:<id>`، `knowledge:section:<id>`،
/// `tajweed:lesson:<id>`، `tajweed:section:<lessonId>:<index>`.
class SearchEntry {
  SearchEntry({
    required this.source,
    required this.ref,
    required this.title,
    required this.location,
    required this.displayText,
    String? searchTitle,
    String? searchBody,
    String? fullText,
    this.attribution,
    this.surahNumber,
    this.ayahNumber,
  }) : fullText = fullText ?? displayText,
       normalizedTitle = normalizeSearchText(searchTitle ?? title),
       normalizedBody = normalizeSearchText(searchBody ?? displayText);

  final SearchSource source;
  final String ref;

  /// عنوان يعرض للمستخدم، مثل «سورة البقرة — الآية 255».
  final String title;

  /// الموضع الدقيق داخل المصدر، مثل «الجزء 3 — صفحة المصحف 42».
  final String location;

  /// النص الأصلي الذي تُقتطع منه مقتطفات النتائج، كما في المصدر.
  final String displayText;

  /// النص الكامل لعرض التفاصيل، كما في المصدر حرفيًا.
  final String fullText;

  /// إسناد المصدر إن اشترط ترخيصه عرضه مع النص (التفسير مثلًا).
  final String? attribution;

  /// للتنقل المباشر في المصحف/التفسير إن انطبق.
  final int? surahNumber;
  final int? ayahNumber;

  /// عنوان ونص مطبّعان للبحث، محسوبان مرة واحدة عند بناء المدخل.
  final String normalizedTitle;
  final String normalizedBody;
}

/// نتيجة بحث واحدة مرتبة بالصلة.
class SearchHit {
  const SearchHit({
    required this.entry,
    required this.kind,
    required this.score,
    required this.snippet,
  });

  final SearchEntry entry;
  final MatchKind kind;

  /// درجة صلة أعلى = أقرب؛ تُبنى من نوع المطابقة ووجودها في العنوان
  /// وقربها من بداية النص. للترتيب فقط، ليست نسبة مئوية.
  final int score;

  /// مقتطف من النص الأصلي حول موضع المطابقة إن أمكن.
  final String snippet;

  SearchSource get source => entry.source;
  String get ref => entry.ref;
  String get title => entry.title;
  String get location => entry.location;
}

/// حصيلة بحث: النتائج المعروضة بعد الحد، والعدد الكلي قبل الحد،
/// وعدّ النتائج لكل مصدر قبل فلترة المصدر (لشرائح الفلترة).
class SearchOutcome {
  const SearchOutcome({
    required this.hits,
    required this.totalMatches,
    required this.countsBySource,
    required this.terms,
    required this.elapsed,
    this.isApproximate = false,
  });

  static const empty = SearchOutcome(
    hits: [],
    totalMatches: 0,
    countsBySource: {},
    terms: [],
    elapsed: Duration.zero,
  );

  final List<SearchHit> hits;

  /// كل المطابقات داخل فلتر المصدر، قبل تطبيق حد العرض.
  final int totalMatches;

  /// مطابقات كل مصدر قبل فلتر المصدر، لكل المصادر (صفر إن لا شيء).
  final Map<SearchSource, int> countsBySource;

  /// كلمات الاستعلام بعد التطبيع، لتظليلها في الواجهة.
  final List<String> terms;

  /// زمن تنفيذ البحث نفسه (قياس فعلي، لعرضه/اختباره).
  final Duration elapsed;

  /// النتائج تقريبية (تصحيح إملائي أو طيّ صوتي) لأن المطابقة
  /// الحرفية وبصيغة الكلمة لم تجدا شيئًا؛ يجب أن تُعلم الواجهة
  /// المستخدم بدل تقديمها كمطابقة مؤكدة.
  final bool isApproximate;

  bool get hasMore => totalMatches > hits.length;
}

/// بناء الفهرس من نصوص المصادر الخام، يعمل في isolate خلفي عبر
/// `compute` (دالة عليا كما يشترط) أو على الخيط الحالي رجوعًا
/// آمنًا إن تعذّر الـisolate. المدخل: نص خام أو null لكل مصدر
/// بترتيب [SearchSource]، ومصادر فشلت قراءتها أصلًا. تحليل كل
/// مصدر معزول: فشله يُسجَّل في `failedSources` (مرتبة بترتيب
/// المصادر) ويُبنى الفهرس بالباقي، كما كان مسار التحميل القديم.
UnifiedSearchIndex _buildIndexFromRaw(
  (List<String?>, List<SearchSource>) input,
) {
  final (rawSources, alreadyFailed) = input;
  final watch = Stopwatch()..start();
  final failed = {...alreadyFailed};

  T? parse<T>(SearchSource source, T Function(String raw) parseRaw) {
    final raw = rawSources[source.index];
    if (raw == null) {
      failed.add(source);
      return null;
    }
    try {
      return parseRaw(raw);
    } catch (_) {
      failed.add(source);
      return null;
    }
  }

  final quranData = parse(SearchSource.quran, quran.QuranData.parse);
  final index = UnifiedSearchIndex.fromData(
    quranData: quranData,
    tafsirData: parse(SearchSource.tafsir, tafsir.TafsirData.parse),
    hadithData: parse(SearchSource.hadith, hadith.HadithData.parse),
    adhkarData: parse(SearchSource.adhkar, adhkar.AdhkarData.parse),
    knowledgeData: parse(SearchSource.knowledge, knowledge.KnowledgeData.parse),
    tajweedData: parse(SearchSource.tajweed, tajweed.TajweedData.parse),
    failedSources: [
      for (final source in SearchSource.values)
        if (failed.contains(source)) source,
    ],
  );
  watch.stop();
  index._buildElapsed = watch.elapsed;
  return index;
}

/// فهرس البحث الموحّد: فهرس مقلوب (inverted index) بالكلمات
/// المطبّعة فوق مداخل كل المصادر (نحو 13 ألف مدخل)، فالبحث يمسح
/// قاموس الكلمات ويتقاطع على قوائم المداخل بدل مسح كل النصوص.
/// بلا أي شبكة.
class UnifiedSearchIndex {
  UnifiedSearchIndex._(this._entries, this.failedSources) {
    _bodyPostings = _postingsOf((e) => e.normalizedBody);
    _titlePostings = _postingsOf((e) => e.normalizedTitle);
    _bodyWordBigrams = _bigramsOf(_bodyPostings.keys);
    _titleWordBigrams = _bigramsOf(_titlePostings.keys);
    _bodyStemWords = _stemWordsOf(_bodyPostings.keys);
    _titleStemWords = _stemWordsOf(_titlePostings.keys);
    entryCountsBySource = {
      for (final s in SearchSource.values)
        s: _entries.where((e) => e.source == s).length,
    };
  }

  static UnifiedSearchIndex _create(
    List<SearchEntry> entries,
    List<SearchSource> failedSources,
  ) {
    final watch = Stopwatch()..start();
    final index = UnifiedSearchIndex._(
      List.unmodifiable(entries),
      List.unmodifiable(failedSources),
    );
    watch.stop();
    index._buildElapsed = watch.elapsed;
    return index;
  }

  /// فهرس من مداخل جاهزة (اختبارات/مصادر إضافية). زمن البناء هنا
  /// يقيس بناء قوائم الكلمات فقط؛ تطبيع المداخل حدث عند إنشائها.
  factory UnifiedSearchIndex.fromEntries(List<SearchEntry> entries) =>
      _create(entries, const []);

  final List<SearchEntry> _entries;

  /// كلمة مطبّعة ← أرقام المداخل التي ترد فيها (مرة لكل مدخل).
  late final Map<String, List<int>> _bodyPostings;
  late final Map<String, List<int>> _titlePostings;

  /// زوج حروف ← كلمات القاموس التي تحويه، لتضييق كلمات المرشحين
  /// بدل مسح القاموس كله لكل كلمة بحث (القاموس نحو 59 ألف كلمة).
  /// يخدم المطابقة الحرفية والتصحيح الإملائي معًا. المفتاح عدد
  /// (وحدتا UTF-16 مركّبتان) لا نص: بناء الفهرس كان يخصّص نصًا
  /// لكل زوج في كل كلمة قاموس، والبحث يخصّص نصًا لكل زوج في
  /// كلمة الاستعلام؛ العدد يكافئهما حرفيًا بلا تخصيص.
  late final Map<int, List<String>> _bodyWordBigrams;
  late final Map<int, List<String>> _titleWordBigrams;

  static int _bigramKey(String text, int at) =>
      (text.codeUnitAt(at) << 16) | text.codeUnitAt(at + 1);

  /// جذع خفيف ← كلمات القاموس ذات الجذع نفسه، لمطابقة صيغة
  /// الكلمة (المسلمون/مسلمين/المسلم) بلا مسح القاموس.
  late final Map<String, List<String>> _bodyStemWords;
  late final Map<String, List<String>> _titleStemWords;

  static Map<String, List<String>> _stemWordsOf(Iterable<String> words) {
    final stems = <String, List<String>>{};
    for (final word in words) {
      (stems[lightArabicStem(word)] ??= []).add(word);
    }
    return stems;
  }

  /// مرشحو آخر كلمات بحث، محدود العدد: تغيير فلتر المصدر أو حد
  /// العرض يعيد البحث نفسه، وكلمة شائعة («الله») مرشحوها آلاف
  /// فإعادة حسابهم كل مرة هي أغلى جزء في البحث.
  final _termCache = <String, (Map<int, MatchKind>, Map<int, MatchKind>)>{};
  static const _termCacheLimit = 16;

  /// مرشحو صيغة الكلمة لآخر كلمات بحث: (مداخل النص، مداخل العنوان).
  final _stemCache = <String, (Set<int>, Set<int>)>{};

  /// مرشحو التصحيح الإملائي لآخر كلمات بحث فشلت حرفيًا وبصيغتها:
  /// مدخل ← (مسافة التحرير، الكلمة المطابقة، في العنوان؟).
  final _fuzzyCache = <String, Map<int, (int, String, bool)>>{};
  static const _fuzzyCacheLimit = 8;

  /// كاش كلمات المقتطفات: كلمة أصلية ← مطبّعتها، وكلمة مطبّعة
  /// ← جذعها/طيّها الصوتي. توليد المقتطف يمسح كلمات نصوص طويلة
  /// (معرفة) ويطبّع كل كلمة حتى موضع المطابقة، والكلمات تتكرر
  /// بين النتائج الخمسين وبين إعادة البحث (فلتر/حد عرض) —
  /// قياس 2026-12-19: مقتطفات المعرفة وحدها كانت أغلب زمن
  /// البحث الدافئ. دوال نقية فالكاش لا يغيّر أي نتيجة؛ محدود
  /// بسقف يُخلى كله عند تجاوزه بدل إدارة LRU، ويُخلى عند ضغط
  /// الذاكرة مع بقية الكاشات.
  final _snippetNormalizedCache = <String, String>{};
  final _snippetStemCache = <String, String>{};
  final _snippetFoldedCache = <String, String>{};
  static const _snippetCacheLimit = 8192;

  String _cachedNormalized(String word) {
    final cached = _snippetNormalizedCache[word];
    if (cached != null) return cached;
    if (_snippetNormalizedCache.length >= _snippetCacheLimit) {
      _snippetNormalizedCache.clear();
    }
    return _snippetNormalizedCache[word] = normalizeSearchText(word);
  }

  String _cachedStem(String normalized) {
    final cached = _snippetStemCache[normalized];
    if (cached != null) return cached;
    if (_snippetStemCache.length >= _snippetCacheLimit) {
      _snippetStemCache.clear();
    }
    return _snippetStemCache[normalized] = lightArabicStem(normalized);
  }

  String _cachedFolded(String normalized) {
    final cached = _snippetFoldedCache[normalized];
    if (cached != null) return cached;
    if (_snippetFoldedCache.length >= _snippetCacheLimit) {
      _snippetFoldedCache.clear();
    }
    return _snippetFoldedCache[normalized] = quran
        .foldNormalizedArabicForDictation(normalized);
  }

  void _clearQueryCaches() {
    _termCache.clear();
    _stemCache.clear();
    _fuzzyCache.clear();
    _snippetNormalizedCache.clear();
    _snippetStemCache.clear();
    _snippetFoldedCache.clear();
    // النصوص المطوية صوتيًا لكل مدخل (أربع نسخ) كاش قابل
    // لإعادة البناء كسولًا كالبقية؛ بقاؤه بعد إخلاء ضغط الذاكرة
    // كان يبقي أثقل جزء من كاشات الاستعلام حيًا ما دامت شاشة
    // البحث ممسكة بالفهرس.
    _foldedEntries = null;
  }

  static Map<int, List<String>> _bigramsOf(Iterable<String> words) {
    final bigrams = <int, List<String>>{};
    for (final word in words) {
      if (word.length < 2) continue;
      for (var i = 0; i + 2 <= word.length; i++) {
        final list = bigrams[_bigramKey(word, i)] ??= [];
        // الكلمات تُمرَّر مرة واحدة، فتكرار الزوج داخل الكلمة
        // نفسها يُكشف بأن آخر عنصر في القائمة هو الكلمة ذاتها —
        // بلا مجموعة «شوهد» لكل كلمة.
        if (list.isEmpty || list.last != word) list.add(word);
      }
    }
    return bigrams;
  }

  Duration _buildElapsed = Duration.zero;

  /// زمن بناء الفهرس كما قيس عند الإنشاء (في [fromData] يشمل
  /// تطبيع كل النصوص وبناء قوائم الكلمات؛ وفي [load] يشمل أيضًا
  /// تحليل JSON المصادر داخل الـisolate الخلفي، ولا يشمل قراءة
  /// الـassets ولا نقل النتيجة إلى الخيط الرئيسي).
  Duration get buildElapsed => _buildElapsed;

  /// مصادر تعذّر تحميلها في [load]؛ الفهرس يعمل بالباقي ويجب أن
  /// تُعلم الواجهة المستخدم بها بدل إخفاء النقص.
  final List<SearchSource> failedSources;

  int get entryCount => _entries.length;

  /// حجم قاموس كلمات النصوص، لقياس الفهرس وتوثيقه.
  int get vocabularySize => _bodyPostings.length;

  /// عدد الجذوع الخفيفة المختلفة في قاموس النصوص.
  int get stemVocabularySize => _bodyStemWords.length;

  /// مجموع روابط كلمة←مدخل في النصوص والعناوين.
  int get postingCount =>
      _bodyPostings.values.fold(0, (sum, list) => sum + list.length) +
      _titlePostings.values.fold(0, (sum, list) => sum + list.length);

  late final Map<SearchSource, int> entryCountsBySource;

  Map<String, List<int>> _postingsOf(String Function(SearchEntry) textOf) {
    final postings = <String, List<int>>{};
    for (var i = 0; i < _entries.length; i++) {
      final text = textOf(_entries[i]);
      if (text.isEmpty) continue;
      // مسح يدوي على المسافات بدل split().toSet() لكل مدخل:
      // النص المطبّع مسافاته مفردة بلا أطراف، والمداخل تُعالج
      // بالترتيب فتكرار الكلمة داخل المدخل يُكشف بأن آخر رقم
      // في قائمتها هو المدخل نفسه — كلمات فريدة لكل مدخل كما
      // كان، بلا قائمة كلمات ولا مجموعة مؤقتة.
      var start = 0;
      while (start < text.length) {
        var end = text.indexOf(' ', start);
        if (end < 0) end = text.length;
        if (end > start) {
          final list = postings[text.substring(start, end)] ??= [];
          if (list.isEmpty || list.last != i) list.add(i);
        }
        start = end + 1;
      }
    }
    return postings;
  }

  /// يبني الفهرس من كائنات البيانات المحلية القائمة. أي مصدر
  /// يُترك null لا يدخل الفهرس (لاختبار مصدر واحد مثلًا).
  /// أقسام المعرفة «قيد المراجعة» لا تُفهرس أبدًا.
  factory UnifiedSearchIndex.fromData({
    quran.QuranData? quranData,
    tafsir.TafsirData? tafsirData,
    hadith.HadithData? hadithData,
    adhkar.AdhkarData? adhkarData,
    knowledge.KnowledgeData? knowledgeData,
    tajweed.TajweedData? tajweedData,
    List<SearchSource> failedSources = const [],
  }) {
    final watch = Stopwatch()..start();
    final entries = <SearchEntry>[
      if (quranData != null) ..._quranEntries(quranData),
      if (tafsirData != null) ..._tafsirEntries(tafsirData, quranData),
      if (hadithData != null) ..._hadithEntries(hadithData),
      if (adhkarData != null) ..._adhkarEntries(adhkarData),
      if (knowledgeData != null) ..._knowledgeEntries(knowledgeData),
      if (tajweedData != null) ..._tajweedEntries(tajweedData),
    ];
    final index = _create(entries, failedSources);
    watch.stop();
    index._buildElapsed = watch.elapsed;
    return index;
  }

  static Future<UnifiedSearchIndex>? _loading;

  /// النسخة المكتملة البناء، لإخلائها عند ضغط الذاكرة دون
  /// انتظار الـFuture. أكبر محتجِز منفرد: نصوص مطبّعة لكل
  /// المصادر وفهرس مقلوب بنحو 413 ألف رابط كلمة←مدخل.
  static UnifiedSearchIndex? _cachedInstance;

  static bool _releasePending = false;
  static bool _loadCompleted = false;

  /// إخلاء عند ضغط الذاكرة: يُسقط المرجع الثابت وكاشات
  /// الاستعلامات حتى لو شاشة البحث مفتوحة تحتفظ بالفهرس؛
  /// إعادة الفتح تعيد البناء من الـassets. إن كان البناء
  /// جاريًا يُترك ليكتمل لمنتظريه ثم يُخلى بدل تخزينه، حتى
  /// لا يبدأ بناء مكرر بالتوازي.
  static void releaseCache() {
    _cachedInstance?._clearQueryCaches();
    _cachedInstance = null;
    if (_loading == null) return;
    if (_loadCompleted) {
      _loading = null;
      _loadCompleted = false;
    } else {
      _releasePending = true;
    }
  }

  /// يحمّل المصادر الستة من الـassets المدمجة بالتوازي ويبني
  /// الفهرس مرة واحدة ثم يعيد النسخة نفسها: إعادة فتح شاشة البحث
  /// لا تعيد تحليل نحو 6.5MB وبناء الفهرس (نحو نصف ثانية مقاسة).
  /// التحليل والبناء في isolate خلفي فلا تتجمد الواجهة عند أول
  /// فتح؛ على الخيط الرئيسي قراءة النصوص الخام فقط (IO غير
  /// حاجبة). لذلك لا يملأ هذا التحميل كاشات بيانات المصادر
  /// المنفردة (المصحف/التفسير/...) على الخيط الرئيسي: صفحاتها
  /// تحمّل بياناتها عند فتحها كما كانت تفعل لو فُتحت قبل البحث،
  /// مقابل ألا يدفع مستخدم البحث ثمن تجميد ولا تُحتجز نسختان
  /// محللتان من كل مصدر.
  /// مصدر يفشل تحميله أو تحليله لا يُسقط البحث كله: يُسجَّل في
  /// [failedSources] (بترتيب المصادر) ويعمل الفهرس بالباقي، لكن
  /// النسخة الناقصة لا تُخزَّن حتى تنجح «إعادة المحاولة» في
  /// استكمالها.
  static Future<UnifiedSearchIndex> load() {
    final loading = _loading;
    if (loading != null) return loading;
    final future = _load();
    _loading = future;
    future.then(
      (index) {
        if (identical(_loading, future)) {
          _loadCompleted = true;
          if (_releasePending) {
            _loading = null;
            _releasePending = false;
            _loadCompleted = false;
            index._clearQueryCaches();
          } else if (index.failedSources.isNotEmpty) {
            _loading = null;
            _loadCompleted = false;
          } else {
            _cachedInstance = index;
          }
        }
      },
      onError: (_) {
        if (identical(_loading, future)) {
          _loading = null;
          _releasePending = false;
          _loadCompleted = false;
        }
      },
    );
    return future;
  }

  /// مسارات الـassets بترتيب [SearchSource] نفسه؛ النص الخام لكل
  /// مصدر يسافر إلى الـisolate الخلفي في موضعه من القائمة.
  static const _assetPaths = [
    quran.quranAssetPath,
    tafsir.tafsirAssetPath,
    hadith.hadithAssetPath,
    adhkar.adhkarAssetPath,
    knowledge.knowledgeAssetPath,
    tajweed.tajweedAssetPath,
  ];

  static Future<UnifiedSearchIndex> _load() async {
    // قراءة خام متوازية غير حاجبة؛ التحليل الثقيل في الخلفية.
    // النص الخام لا يبقى في كاش rootBundle بعد القراءة (نحو
    // 6.5MB) كما تفعل محمّلات المصادر المنفردة.
    final failed = <SearchSource>[];
    final rawSources = await Future.wait([
      for (var i = 0; i < _assetPaths.length; i++)
        () async {
          try {
            return await rootBundle.loadString(_assetPaths[i]);
          } catch (_) {
            failed.add(SearchSource.values[i]);
            return null;
          } finally {
            rootBundle.evict(_assetPaths[i]);
          }
        }(),
    ]);
    return _buildInBackground(rawSources, failed);
  }

  /// يبني الفهرس من نصوص المصادر الخام في isolate خلفي. إن تعذّر
  /// تشغيل الـisolate أصلًا (منصة لا تدعمه/فشل إقلاع) يُبنى على
  /// الخيط الحالي بدل إسقاط البحث: تجميد لحظي في مسار استثنائي
  /// أهون من بحث مكسور، والمسار الطبيعي لا يمر به.
  static Future<UnifiedSearchIndex> _buildInBackground(
    List<String?> rawSources,
    List<SearchSource> alreadyFailed, {
    bool simulateBackgroundFailure = false,
  }) async {
    try {
      if (simulateBackgroundFailure) {
        throw StateError('simulated background failure');
      }
      return await compute(_buildIndexFromRaw, (rawSources, alreadyFailed));
    } catch (_) {
      return _buildIndexFromRaw((rawSources, alreadyFailed));
    }
  }

  /// مدخل اختبارات لمسار البناء الخلفي نفسه: نص خام (أو null
  /// لمصدر تعذّرت قراءته) لكل مصدر بترتيب [SearchSource].
  @visibleForTesting
  static Future<UnifiedSearchIndex> buildFromRawInBackgroundForTesting(
    List<String?> rawInSourceOrder, {
    List<SearchSource> alreadyFailed = const [],
    bool simulateBackgroundFailure = false,
  }) {
    if (rawInSourceOrder.length != SearchSource.values.length) {
      throw ArgumentError.value(
        rawInSourceOrder.length,
        'rawInSourceOrder',
        'must hold one entry per SearchSource',
      );
    }
    return _buildInBackground(
      rawInSourceOrder,
      alreadyFailed,
      simulateBackgroundFailure: simulateBackgroundFailure,
    );
  }

  /// أقصى كلمات استعلام تُبحث؛ ما زاد يُهمل (بحث AND بعشرات
  /// الكلمات لا معنى له ويكلّف مسح كل النصوص لكل كلمة).
  static const maxTerms = 12;

  /// بحث شامل بثلاث طبقات مرتبة: حرفي (كل كلمات الاستعلام تظهر
  /// AND في العنوان أو النص، والعبارة الكاملة ترفع الصلة)، ثم
  /// بصيغة الكلمة ([lightArabicStem])، ثم — فقط إن خلت الطبقتان
  /// في كل المصادر — تقريبي موسوم: تصحيح إملائي بمسافة تحرير
  /// محدودة، فإن لم يجد فطيّ صوتي لما يشبه النطق. استعلام أقصر
  /// من حرفين بعد التطبيع لا يعيد شيئًا (حرف واحد يغرق النتائج).
  ///
  /// [sources] فلتر مصادر (null أو فارغ = الكل)، و[limit] حد العرض
  /// يُقيَّد بين 1 و500. العدّ لكل مصدر يُحسب قبل الفلتر دائمًا،
  /// ويشمل طبقة صيغة الكلمة لأنها نتائج معروضة فعلًا.
  SearchOutcome search(
    String query, {
    Set<SearchSource>? sources,
    int limit = 50,
  }) {
    final watch = Stopwatch()..start();
    // لصق نص ضخم في حقل البحث لا يُطبَّع ويُقسَّم كاملًا: البحث
    // يأخذ [maxTerms] كلمات أصلًا، فما بعد حد سخي لا يغيّر نتيجة.
    final boundedQuery = query.length > 1000 ? query.substring(0, 1000) : query;
    final phrase = normalizeSearchText(boundedQuery);
    final terms = phrase
        .split(' ')
        .where((term) => term.isNotEmpty)
        .take(maxTerms)
        .toList();
    if (phrase.length < 2 || terms.isEmpty) {
      watch.stop();
      return SearchOutcome(
        hits: const [],
        totalMatches: 0,
        countsBySource: {for (final s in SearchSource.values) s: 0},
        terms: terms,
        elapsed: watch.elapsed,
      );
    }
    final effectivePhrase = terms.join(' ');
    final counts = {for (final s in SearchSource.values) s: 0};
    final scored =
        <(int, SearchEntry, MatchKind, int)>[]; // order, entry, kind, score

    // مرشحو كل كلمة من الفهرس المقلوب (حرفي وبصيغة الكلمة)، ثم
    // تقاطعهم (AND): مدخل لا يحوي كل الكلمات بإحدى الصيغتين لا
    // يُفحص أصلًا.
    final perTerm = [for (final term in terms) _termCandidates(term)];
    final perTermStem = [for (final term in terms) _stemCandidates(term)];
    bool literalHit(int t, int id) =>
        perTerm[t].$1.containsKey(id) || perTerm[t].$2.containsKey(id);
    bool stemHit(int t, int id) =>
        perTermStem[t].$1.contains(id) || perTermStem[t].$2.contains(id);
    var smallestTerm = 0;
    var smallestSize = 1 << 62;
    for (var t = 0; t < terms.length; t++) {
      final size =
          perTerm[t].$1.length +
          perTerm[t].$2.length +
          perTermStem[t].$1.length +
          perTermStem[t].$2.length;
      if (size < smallestSize) {
        smallestSize = size;
        smallestTerm = t;
      }
    }
    // حلقات صريحة بلا قوائم مؤقتة لكل مرشح: كلمة شائعة مرشحوها
    // آلاف، وقائمة أرقام الكلمات لكل مرشح كانت تخصيصًا عبثيًا
    // في أحرّ حلقة في البحث.
    final candidateIds = <int>{
      ...perTerm[smallestTerm].$1.keys,
      ...perTerm[smallestTerm].$2.keys,
      ...perTermStem[smallestTerm].$1,
      ...perTermStem[smallestTerm].$2,
    };

    for (final order in candidateIds) {
      var allTermsHit = true;
      var literalTerms = 0;
      for (var t = 0; t < terms.length; t++) {
        if (literalHit(t, order)) {
          literalTerms++;
        } else if (!stemHit(t, order)) {
          allTermsHit = false;
          break;
        }
      }
      if (!allTermsHit) continue;
      final entry = _entries[order];
      final (MatchKind, int)? match;
      if (literalTerms < terms.length) {
        // كلمة على الأقل لم تطابق إلا بصيغتها: طبقة الجذع كلها
        // دون أي حرفي مهما كانت بقية الكلمات تامة.
        var inTitle = false;
        for (var t = 0; t < terms.length; t++) {
          if (perTerm[t].$2.containsKey(order) ||
              perTermStem[t].$2.contains(order)) {
            inTitle = true;
            break;
          }
        }
        match = (MatchKind.stem, 300 + 30 * literalTerms + (inTitle ? 100 : 0));
      } else if (terms.length == 1) {
        // نوع مطابقة الكلمة الواحدة يأتي من علاقتها بكلمات الفهرس
        // مباشرة، بلا مسح نص المدخل (مهم لكلمة شائعة بآلاف النتائج).
        match = _singleTermMatch(entry, effectivePhrase, perTerm.single, order);
      } else {
        // عبارة متعددة: المرشحون قلائل، نتحقق من العبارة الكاملة
        // وموضعها في النص نفسه لترتيب أدق.
        match = _match(entry, effectivePhrase, terms);
      }
      if (match == null) continue;
      counts[entry.source] = counts[entry.source]! + 1;
      if (sources != null &&
          sources.isNotEmpty &&
          !sources.contains(entry.source)) {
        continue;
      }
      scored.add((order, entry, match.$1, match.$2));
    }

    // لا مطابقة حرفية ولا بصيغة الكلمة في أي مصدر: رجوع تقريبي
    // موسوم — تصحيح إملائي بمسافة تحرير محدودة أولًا (الأدق)،
    // فإن لم يجد فطيّ صوتي لما يشبه نطق الاستعلام (كتابة بالأذن
    // أو إملاء لوحة مفاتيح النظام). وجود مطابقة أدق في مصدر آخر
    // غير المفلتر يمنع الرجوع حتى لا تُخفى نتائج مؤكدة خلف تخمين.
    if (counts.values.every((count) => count == 0)) {
      var outcome = _fuzzySearch(terms, sources: sources, limit: limit);
      if (outcome.totalMatches == 0 &&
          outcome.countsBySource.values.every((count) => count == 0)) {
        outcome = _approximateSearch(
          effectivePhrase,
          terms,
          sources: sources,
          limit: limit,
        );
      }
      watch.stop();
      return SearchOutcome(
        hits: outcome.hits,
        totalMatches: outcome.totalMatches,
        countsBySource: outcome.countsBySource,
        terms: terms,
        elapsed: watch.elapsed,
        // العلم يصف النتائج المعروضة بعد فلتر المصدر؛ العدّ
        // قبل الفلتر يبقى في الشرائح وحده، فلا إشعار تقريبي
        // فوق قائمة فارغة.
        isApproximate: outcome.totalMatches > 0,
      );
    }

    // الطبقة قبل الدرجة: حرفي كله فوق صيغة الكلمة مهما تقاربت
    // الدرجات (كلمات متفرقة حرفية درجتها قد تنخفض عن جذعية).
    scored.sort((a, b) {
      final byKind = a.$3.index.compareTo(b.$3.index);
      if (byKind != 0) return byKind;
      final byScore = b.$4.compareTo(a.$4);
      if (byScore != 0) return byScore;
      final bySource = a.$2.source.index.compareTo(b.$2.source.index);
      if (bySource != 0) return bySource;
      return a.$1.compareTo(b.$1);
    });

    final cappedLimit = limit.clamp(1, 500);
    final hits = [
      for (final item in scored.take(cappedLimit))
        SearchHit(
          entry: item.$2,
          kind: item.$3,
          score: item.$4,
          snippet: _snippet(item.$2.displayText, terms, kind: item.$3),
        ),
    ];
    watch.stop();
    return SearchOutcome(
      hits: hits,
      totalMatches: scored.length,
      countsBySource: counts,
      terms: terms,
      elapsed: watch.elapsed,
    );
  }

  /// نصوص مطوية صوتيًا لكل مدخل (عنوان، متن، ونسختاهما بلا
  /// مسافات)، تُبنى كسولًا عند أول بحث تقريبي فقط: البحث الحرفي
  /// لا يدفع ثمنها أبدًا، والنسخ بلا مسافات تُبنى مرة لا كل بحث.
  List<(String, String, String, String)>? _foldedEntries;

  List<(String, String, String, String)> get _folded => _foldedEntries ??= [
    for (final entry in _entries)
      () {
        final title = quran.foldNormalizedArabicForDictation(
          entry.normalizedTitle,
        );
        final body = quran.foldNormalizedArabicForDictation(
          entry.normalizedBody,
        );
        return (
          title,
          body,
          title.replaceAll(' ', ''),
          body.replaceAll(' ', ''),
        );
      }(),
  ];

  /// بحث تقريبي صوتيًا بعد فشل الحرفي كليًا: العبارة مطوية
  /// ([quran.foldNormalizedArabicForDictation]) داخل العنوان/المتن
  /// مطويين، أو بلا مسافات في الطرفين (إملاء يلصق «الحمدلله» أو
  /// يفصل «إن شاء الله»)، أو كل الكلمات مطوية متفرقة. الدرجات
  /// دون أي درجة حرفية، والعدّ قبل فلتر المصدر كالبحث الحرفي.
  ///
  /// حرّاس ضد الإغراق: عبارة مطوية أقصر من 3 حروف بلا مسافات لا
  /// تُبحث («قل» مطوية «ال» تطابق كل شيء)، وكلمة واحدة لا يغيّرها
  /// الطيّ لا تُعاد لأن الحرفية فشلت بها أصلًا.
  SearchOutcome _approximateSearch(
    String phrase,
    List<String> terms, {
    Set<SearchSource>? sources,
    required int limit,
  }) {
    final counts = {for (final s in SearchSource.values) s: 0};
    SearchOutcome empty() => SearchOutcome(
      hits: const [],
      totalMatches: 0,
      countsBySource: counts,
      terms: terms,
      elapsed: Duration.zero,
    );
    final foldedPhrase = quran.foldNormalizedArabicForDictation(phrase);
    final joinedPhrase = foldedPhrase.replaceAll(' ', '');
    if (joinedPhrase.length < 3) return empty();
    if (terms.length == 1 && foldedPhrase == phrase) return empty();
    final foldedTerms = [
      for (final term in terms) quran.foldNormalizedArabicForDictation(term),
    ].where((term) => term.isNotEmpty).toList();
    if (foldedTerms.isEmpty) return empty();

    final folded = _folded;
    final scored = <(int, SearchEntry, int)>[]; // order, entry, score
    for (var order = 0; order < _entries.length; order++) {
      final (title, body, joinedTitle, joinedBody) = folded[order];
      final score = _approximateScore(
        title,
        body,
        joinedTitle,
        joinedBody,
        foldedPhrase,
        joinedPhrase,
        foldedTerms,
      );
      if (score == null) continue;
      final entry = _entries[order];
      counts[entry.source] = counts[entry.source]! + 1;
      if (sources != null &&
          sources.isNotEmpty &&
          !sources.contains(entry.source)) {
        continue;
      }
      scored.add((order, entry, score));
    }
    scored.sort((a, b) {
      final byScore = b.$3.compareTo(a.$3);
      if (byScore != 0) return byScore;
      final bySource = a.$2.source.index.compareTo(b.$2.source.index);
      if (bySource != 0) return bySource;
      return a.$1.compareTo(b.$1);
    });
    final cappedLimit = limit.clamp(1, 500);
    return SearchOutcome(
      hits: [
        for (final item in scored.take(cappedLimit))
          SearchHit(
            entry: item.$2,
            kind: MatchKind.approximate,
            score: item.$3,
            snippet: _snippet(
              item.$2.displayText,
              terms,
              kind: MatchKind.approximate,
            ),
          ),
      ],
      totalMatches: scored.length,
      countsBySource: counts,
      terms: terms,
      elapsed: Duration.zero,
      isApproximate: scored.isNotEmpty,
    );
  }

  /// درجة تقريبية أو null: عبارة في العنوان، ثم المتن، ثم ملصقة
  /// بلا مسافات، ثم كلمات متفرقة — وقرب الموضع يرفع قليلًا.
  int? _approximateScore(
    String title,
    String body,
    String joinedTitle,
    String joinedBody,
    String foldedPhrase,
    String joinedPhrase,
    List<String> foldedTerms,
  ) {
    int near(int position) => position < 2000 ? (2000 - position) ~/ 20 : 0;
    final inTitle = title.indexOf(foldedPhrase);
    if (inTitle >= 0) return 900 + near(inTitle);
    final inBody = body.indexOf(foldedPhrase);
    if (inBody >= 0) return 800 + near(inBody);
    if (joinedPhrase != foldedPhrase) {
      final inJoinedTitle = joinedTitle.indexOf(joinedPhrase);
      if (inJoinedTitle >= 0) return 700 + near(inJoinedTitle);
      final inJoinedBody = joinedBody.indexOf(joinedPhrase);
      if (inJoinedBody >= 0) return 600 + near(inJoinedBody);
    }
    if (foldedTerms.length < 2) return null;
    var titleTerms = 0;
    for (final term in foldedTerms) {
      if (title.contains(term)) {
        titleTerms++;
      } else if (!body.contains(term)) {
        return null;
      }
    }
    return 400 + 50 * titleTerms;
  }

  /// مرشحو كلمة واحدة من الفهرس المقلوب: (أفضل نوع مطابقة في النص
  /// لكل مدخل، وأفضل نوع في العنوان). كلمة الاستعلام بلا مسافات،
  /// فهي داخل نص مدخل iff هي داخل إحدى كلماته المفهرسة — لذلك مسح
  /// القاموس يكفي ولا حاجة لمسح النصوص.
  (Map<int, MatchKind>, Map<int, MatchKind>) _termCandidates(String term) {
    final cached = _termCache.remove(term);
    if (cached != null) {
      _termCache[term] = cached; // الأحدث استخدامًا في الآخر
      return cached;
    }
    final result = _computeTermCandidates(term);
    _termCache[term] = result;
    if (_termCache.length > _termCacheLimit) {
      _termCache.remove(_termCache.keys.first);
    }
    return result;
  }

  (Map<int, MatchKind>, Map<int, MatchKind>) _computeTermCandidates(
    String term,
  ) {
    Map<int, MatchKind> collect(
      Iterable<String> words,
      Map<String, List<int>> postings,
    ) {
      final result = <int, MatchKind>{};
      for (final word in words) {
        final kind = _wordKind(word, term);
        if (kind == null) continue;
        for (final id in postings[word]!) {
          final previous = result[id];
          if (previous == null || kind.index < previous.index) {
            result[id] = kind;
          }
        }
      }
      return result;
    }

    // كلمات مرشحة: أندر زوج حروف في كلمة البحث يضيّق القاموس
    // (كلمة تحوي البحث تحوي كل أزواجه حتمًا). زوج غائب = لا مرشحين.
    // العناوين أيضًا بفهرس أزواج: مسح قاموسها كاملًا لكل كلمة
    // بحث باردة كان يدفع ثمن آلاف الكلمات بلا داعٍ.
    Iterable<String> narrowed(
      Map<int, List<String>> bigrams,
      Iterable<String> allWords,
    ) {
      if (term.length < 2) return allWords;
      List<String>? rarest;
      for (var i = 0; i + 2 <= term.length; i++) {
        final words = bigrams[_bigramKey(term, i)];
        if (words == null) return const [];
        if (rarest == null || words.length < rarest.length) rarest = words;
      }
      return rarest ?? const [];
    }

    return (
      collect(narrowed(_bodyWordBigrams, _bodyPostings.keys), _bodyPostings),
      collect(narrowed(_titleWordBigrams, _titlePostings.keys), _titlePostings),
    );
  }

  /// مداخل تطابق كلمة بصيغتها: كلمات القاموس ذات الجذع الخفيف
  /// نفسه، في النص والعنوان. تشمل الحرفي نفسه؛ التصنيف في
  /// [search] يقدّم الحرفي دائمًا فلا ازدواج في النتائج.
  (Set<int>, Set<int>) _stemCandidates(String term) {
    final cached = _stemCache.remove(term);
    if (cached != null) {
      _stemCache[term] = cached;
      return cached;
    }
    final stem = lightArabicStem(term);
    Set<int> collect(
      Map<String, List<String>> stemWords,
      Map<String, List<int>> postings,
    ) {
      final result = <int>{};
      for (final word in stemWords[stem] ?? const <String>[]) {
        result.addAll(postings[word]!);
      }
      return result;
    }

    final result = (
      collect(_bodyStemWords, _bodyPostings),
      collect(_titleStemWords, _titlePostings),
    );
    _stemCache[term] = result;
    if (_stemCache.length > _termCacheLimit) {
      _stemCache.remove(_stemCache.keys.first);
    }
    return result;
  }

  /// بحث التصحيح الإملائي: كل كلمة يجب أن تطابق حرفيًا أو
  /// بصيغتها أو بكلمة على مسافة تحرير محدودة منها
  /// ([_maxFuzzyDistance])، وكلمة على الأقل بمسافة فعلية —
  /// وإلا لكانت النتيجة من الطبقتين الأدق أصلًا. لا يُستدعى
  /// إلا بعد خلّوهما في كل المصادر، ونتائجه موسومة تقريبية.
  SearchOutcome _fuzzySearch(
    List<String> terms, {
    Set<SearchSource>? sources,
    required int limit,
  }) {
    final counts = {for (final s in SearchSource.values) s: 0};
    final perTerm = [for (final term in terms) _fuzzyCandidates(term)];
    if (perTerm.any((map) => map.isEmpty)) {
      return SearchOutcome(
        hits: const [],
        totalMatches: 0,
        countsBySource: counts,
        terms: terms,
        elapsed: Duration.zero,
      );
    }
    final smallest = perTerm.reduce((a, b) => a.length <= b.length ? a : b);
    final scored = <(int, SearchEntry, int, List<String>)>[];
    for (final order in smallest.keys) {
      if (!perTerm.every((map) => map.containsKey(order))) continue;
      var totalDistance = 0;
      var titleTerms = 0;
      final matchedWords = <String>[];
      for (final map in perTerm) {
        final (distance, word, inTitle) = map[order]!;
        totalDistance += distance;
        if (inTitle) titleTerms++;
        matchedWords.add(word);
      }
      if (totalDistance == 0) continue;
      final entry = _entries[order];
      // الكلمات المصححة متجاورة بالترتيب ترفع النتيجة فوق
      // المتفرقة، كالعبارة الحرفية تمامًا.
      final matchedPhrase = matchedWords.join(' ');
      // مسح متن طويل (تفسير مطول) لكل مرشح أغلى من قيمة العلاوة؛
      // فوق السقف يبقى الترتيب بالمسافة والعنوان والمصدر.
      final phraseBonus = entry.normalizedTitle.contains(matchedPhrase)
          ? 200
          : entry.normalizedBody.length <= 4000 &&
                entry.normalizedBody.contains(matchedPhrase)
          ? 150
          : 0;
      final score = 400 - 60 * totalDistance + 50 * titleTerms + phraseBonus;
      counts[entry.source] = counts[entry.source]! + 1;
      if (sources != null &&
          sources.isNotEmpty &&
          !sources.contains(entry.source)) {
        continue;
      }
      scored.add((order, entry, score, matchedWords));
    }
    scored.sort((a, b) {
      final byScore = b.$3.compareTo(a.$3);
      if (byScore != 0) return byScore;
      final bySource = a.$2.source.index.compareTo(b.$2.source.index);
      if (bySource != 0) return bySource;
      return a.$1.compareTo(b.$1);
    });
    final cappedLimit = limit.clamp(1, 500);
    return SearchOutcome(
      hits: [
        for (final item in scored.take(cappedLimit))
          SearchHit(
            entry: item.$2,
            kind: MatchKind.approximate,
            score: item.$3,
            snippet: _snippet(
              item.$2.displayText,
              terms,
              kind: MatchKind.approximate,
              needles: item.$4,
            ),
          ),
      ],
      totalMatches: scored.length,
      countsBySource: counts,
      terms: terms,
      elapsed: Duration.zero,
      isApproximate: scored.isNotEmpty,
    );
  }

  /// مرشحو كلمة واحدة للتصحيح الإملائي: مدخل ← (المسافة، الكلمة
  /// المطابقة، في العنوان؟). الحرفي وبصيغة الكلمة بمسافة صفر،
  /// وكلمات القاموس القريبة بمسافتها الفعلية. كلمات المرشحين
  /// من أزواج الحروف وصور حذف/تبديل مولّدة (كاتب/كتاب لا
  /// يشاركان زوجًا) مع ترشيح بالطول قبل حساب المسافة، وقاموس
  /// العناوين الصغير يُمسح كاملًا.
  Map<int, (int, String, bool)> _fuzzyCandidates(String term) {
    final cached = _fuzzyCache.remove(term);
    if (cached != null) {
      _fuzzyCache[term] = cached;
      return cached;
    }
    final result = <int, (int, String, bool)>{};
    void offer(int id, int distance, String word, bool inTitle) {
      final previous = result[id];
      if (previous == null ||
          distance < previous.$1 ||
          (distance == previous.$1 && inTitle && !previous.$3)) {
        result[id] = (distance, word, inTitle);
      }
    }

    final literal = _termCandidates(term);
    final stem = _stemCandidates(term);
    for (final id in {...literal.$1.keys, ...stem.$1}) {
      offer(id, 0, term, false);
    }
    for (final id in {...literal.$2.keys, ...stem.$2}) {
      offer(id, 0, term, true);
    }

    final maxDistance = _maxFuzzyDistance(term);
    if (maxDistance > 0) {
      bool nearWord(String word) =>
          word != term &&
          (word.length - term.length).abs() <= maxDistance &&
          !_hasDigit(word);
      int? distanceOf(String word) {
        final distance = _boundedEditDistance(term, word, maxDistance);
        if (distance > maxDistance) return null;
        // مسافة 2 تشترط ثبات الحرف الأول: خطآن أحدهما في أول
        // الكلمة تخمين أبعد من أن يُعرض.
        if (distance == 2 && word.codeUnitAt(0) != term.codeUnitAt(0)) {
          return null;
        }
        return distance;
      }

      final candidateWords = <String>{};
      for (var i = 0; i + 2 <= term.length; i++) {
        final words = _bodyWordBigrams[_bigramKey(term, i)];
        if (words != null) candidateWords.addAll(words);
      }
      // تبديل حرفين أو حرف زائد قد لا يشارك أي زوج حروف مع
      // الصحيحة (كاتب/كتاب)، فتُولَّد صور الحذف والتبديل
      // وتُفحص في القاموس مباشرة بمسافة 1.
      if (maxDistance >= 1) {
        for (var i = 0; i < term.length; i++) {
          candidateWords.add(term.replaceRange(i, i + 1, ''));
          if (i + 1 < term.length) {
            candidateWords.add(
              term.replaceRange(i, i + 2, '${term[i + 1]}${term[i]}'),
            );
          }
        }
      }
      for (final word in candidateWords) {
        // صورة مولّدة قد لا توجد في القاموس أصلًا.
        final postings = _bodyPostings[word];
        if (postings == null || !nearWord(word)) continue;
        final distance = distanceOf(word);
        if (distance == null) continue;
        for (final id in postings) {
          offer(id, distance, word, false);
        }
      }
      for (final word in _titlePostings.keys) {
        if (!nearWord(word)) continue;
        final distance = distanceOf(word);
        if (distance == null) continue;
        for (final id in _titlePostings[word]!) {
          offer(id, distance, word, true);
        }
      }
    }

    _fuzzyCache[term] = result;
    if (_fuzzyCache.length > _fuzzyCacheLimit) {
      _fuzzyCache.remove(_fuzzyCache.keys.first);
    }
    return result;
  }

  MatchKind? _wordKind(String word, String term) {
    if (word == term) return MatchKind.exact;
    if (word.startsWith(term)) return MatchKind.prefix;
    if (word.contains(term)) return MatchKind.partial;
    return null;
  }

  /// درجة صلة موحدة: نوع المطابقة أساسًا، ثم وجودها في العنوان،
  /// ثم قربها من بداية النص إن عُرف موضعها.
  int _score(
    MatchKind kind,
    MatchKind? titleKind, {
    bool titleEqualsPhrase = false,
    int? position,
  }) {
    var score = switch (kind) {
      MatchKind.exact => 3000,
      MatchKind.prefix => 2000,
      MatchKind.partial => 1000,
      MatchKind.stem => 300,
      MatchKind.approximate => 0,
    };
    if (titleKind != null) {
      score += switch (titleKind) {
        MatchKind.exact => 600,
        MatchKind.prefix => 400,
        MatchKind.partial => 200,
        MatchKind.stem => 100,
        MatchKind.approximate => 0,
      };
      if (titleEqualsPhrase) score += 600;
    }
    if (position != null && position < 2000) {
      score += (2000 - position) ~/ 20;
    }
    return score;
  }

  (MatchKind, int) _singleTermMatch(
    SearchEntry entry,
    String term,
    (Map<int, MatchKind>, Map<int, MatchKind>) candidates,
    int order,
  ) {
    final bodyKind = candidates.$1[order];
    final titleKind = candidates.$2[order];
    final kind = _betterKind(bodyKind, titleKind)!;
    return (
      kind,
      _score(kind, titleKind, titleEqualsPhrase: entry.normalizedTitle == term),
    );
  }

  /// يطابق مدخلًا واحدًا ويعيد (نوع المطابقة، الدرجة) أو null.
  (MatchKind, int)? _match(
    SearchEntry entry,
    String phrase,
    List<String> terms,
  ) {
    final titleMatch = _phraseMatch(entry.normalizedTitle, phrase);
    final bodyMatch = _phraseMatch(entry.normalizedBody, phrase);

    MatchKind? kind;
    var score = 0;
    if (titleMatch != null || bodyMatch != null) {
      final best = _betterKind(titleMatch?.$1, bodyMatch?.$1)!;
      kind = best;
      score = _score(
        best,
        titleMatch?.$1,
        titleEqualsPhrase: entry.normalizedTitle == phrase,
        // قرب المطابقة من بداية النص يرفعها قليلًا دون قلب الترتيب.
        position: bodyMatch?.$2 ?? titleMatch!.$2,
      );
    } else {
      // لا عبارة كاملة: كل الكلمات يجب أن تظهر متفرقة (AND).
      if (terms.length < 2) return null;
      for (final term in terms) {
        if (!entry.normalizedTitle.contains(term) &&
            !entry.normalizedBody.contains(term)) {
          return null;
        }
      }
      kind = MatchKind.partial;
      score = 500;
      // كلمات في العنوان ترفع النتيجة المتفرقة فوق غيرها.
      score +=
          50 *
          terms.where((term) => entry.normalizedTitle.contains(term)).length;
    }
    return (kind, score);
  }

  MatchKind? _betterKind(MatchKind? a, MatchKind? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a.index <= b.index ? a : b;
  }

  /// يبحث عن [phrase] في [text] المطبّع ويعيد (النوع، موضع أول
  /// مطابقة من أفضل نوع وُجد) أو null. يفحص عددًا محدودًا من
  /// المواضع حتى لا يكلّف نص طويل مليء بالتكرار مسحًا كاملًا
  /// لكل موضع؛ أول مطابقة تامة تنهي البحث فورًا.
  (MatchKind, int)? _phraseMatch(String text, String phrase) {
    if (text.isEmpty) return null;
    MatchKind? bestKind;
    var bestPosition = 0;
    var from = 0;
    for (var seen = 0; seen < 50; seen++) {
      final at = text.indexOf(phrase, from);
      if (at < 0) break;
      final beforeOk = at == 0 || text.codeUnitAt(at - 1) == 0x20;
      final end = at + phrase.length;
      final afterOk = end == text.length || text.codeUnitAt(end) == 0x20;
      final kind = beforeOk && afterOk
          ? MatchKind.exact
          : beforeOk
          ? MatchKind.prefix
          : MatchKind.partial;
      if (bestKind == null || kind.index < bestKind.index) {
        bestKind = kind;
        bestPosition = at;
        if (kind == MatchKind.exact) break;
      }
      from = at + 1;
    }
    return bestKind == null ? null : (bestKind, bestPosition);
  }

  /// مقتطف من النص الأصلي حول أول كلمة تطابق أحد مصطلحات البحث،
  /// بنافذة كلمات قبلها وبعدها. التطبيع يحذف حروفًا فلا يصح قصّ
  /// الأصلي بمواضع المطبّع؛ لذلك نمسح كلمات الأصلي ونطبّع كل كلمة.
  /// المسح مقيّد بسقف كلمات حتى لا يكلّف باب كتاب طويل كل نتيجة.
  ///
  /// تنفيذ متدفق مكافئ حرفيًا للقديم (`replaceAll(\\s+,' ')`
  /// ثم `split(' ')` على النص كله): الكلمات تُقرأ من الأصلي
  /// تباعًا ولا يُقرأ ما بعد نافذة المقتطف، وتطبيع/جذع/طيّ كل
  /// كلمة من كاش محدود ([_cachedNormalized] وأخواتها). قياس
  /// 2026-12-19: النصوص الطويلة (معرفة) كانت تجعل المقتطفات
  /// أغلب زمن البحث الدافئ رغم كاش المرشحين.
  static bool _isRegexSpace(int unit) =>
      unit == 0x20 ||
      (unit >= 0x09 && unit <= 0x0D) ||
      unit == 0x00A0 ||
      unit == 0x1680 ||
      (unit >= 0x2000 && unit <= 0x200A) ||
      unit == 0x2028 ||
      unit == 0x2029 ||
      unit == 0x202F ||
      unit == 0x205F ||
      unit == 0x3000 ||
      unit == 0xFEFF;

  String _snippet(
    String original,
    List<String> terms, {
    MatchKind kind = MatchKind.exact,
    List<String>? needles,
  }) {
    // قارئ كلمات متدفق: كلمات الأصلي مفصولة بمسافات regex، وهي
    // حرفيًا كلمات النص المطويّ المسافات بعد قصّ أطرافه.
    final words = <String>[];
    var cursor = 0;
    var exhausted = false;
    String? wordAt(int index) {
      while (words.length <= index && !exhausted) {
        while (cursor < original.length &&
            _isRegexSpace(original.codeUnitAt(cursor))) {
          cursor++;
        }
        if (cursor >= original.length) {
          exhausted = true;
          break;
        }
        final start = cursor;
        while (cursor < original.length &&
            !_isRegexSpace(original.codeUnitAt(cursor))) {
          cursor++;
        }
        words.add(original.substring(start, cursor));
      }
      return index < words.length ? words[index] : null;
    }

    // نص مطويّ قصير يعود كله: يُحسم بجمع الكلمات حتى يتجاوز
    // الطول المطويّ السقف أو تنفد الكلمات، بلا قراءة الباقي.
    var flatLength = 0;
    for (var i = 0; ; i++) {
      final word = wordAt(i);
      if (word == null) return words.join(' ');
      flatLength += word.length + (i > 0 ? 1 : 0);
      if (flatLength > 220) break;
    }

    var matchWord = -1;
    const scanLimit = 4000;
    // موضع المطابقة بحسب طبقتها: حرفي بالاحتواء، وبصيغة الكلمة
    // بتساوي الجذع، وتقريبي بالطيّ الصوتي أو مسافة التحرير —
    // وإلا لم يُعثر على الموضع أصلًا وقُصّ من أول النص.
    final termStems = [for (final term in terms) lightArabicStem(term)];
    // إبر جاهزة (الكلمات المصححة في التصحيح الإملائي) تُغني عن
    // إعادة حساب الطيّ/المسافة لكل كلمة في نص طويل.
    if (needles != null) {
      for (var i = 0; i < scanLimit; i++) {
        final word = wordAt(i);
        if (word == null) break;
        final normalized = _cachedNormalized(word);
        if (normalized.isNotEmpty && needles.any(normalized.contains)) {
          matchWord = i;
          break;
        }
      }
    }
    // طيّ كلمات البحث وحدود مسافتها مرة واحدة للمقتطف كله، لا
    // لكل كلمة ممسوحة (مكافئ isApproximateWordMatch حرفيًا).
    final foldedTerms = kind == MatchKind.approximate
        ? [
            for (final term in terms)
              quran.foldNormalizedArabicForDictation(term),
          ]
        : const <String>[];
    bool approximateMatches(String normalized) {
      for (var t = 0; t < terms.length; t++) {
        final term = terms[t];
        if (normalized.contains(term)) return true;
        final foldedTerm = foldedTerms[t];
        if (foldedTerm.isNotEmpty &&
            _cachedFolded(normalized).contains(foldedTerm)) {
          return true;
        }
        final max = _maxFuzzyDistance(term);
        if (max > 0 &&
            (normalized.length - term.length).abs() <= max &&
            _boundedEditDistance(term, normalized, max) <= max) {
          return true;
        }
      }
      return false;
    }

    bool matches(String normalized) => switch (kind) {
      MatchKind.exact ||
      MatchKind.prefix ||
      MatchKind.partial => terms.any(normalized.contains),
      MatchKind.stem =>
        terms.any(normalized.contains) ||
            termStems.contains(_cachedStem(normalized)),
      MatchKind.approximate => approximateMatches(normalized),
    };
    if (matchWord < 0) {
      for (var i = 0; i < scanLimit; i++) {
        final word = wordAt(i);
        if (word == null) break;
        final normalized = _cachedNormalized(word);
        if (normalized.isEmpty) continue;
        if (matches(normalized)) {
          matchWord = i;
          break;
        }
      }
    }
    if (matchWord < 0) {
      // بادئة النص المطويّ حتى تجاوز 220 حرفًا تكفي لقصّ البداية
      // كما كان يفعل القصّ من النص المطويّ الكامل.
      var prefixLength = 0;
      var count = 0;
      while (prefixLength <= 220) {
        final word = wordAt(count);
        if (word == null) break;
        prefixLength += word.length + (count > 0 ? 1 : 0);
        count++;
      }
      final prefix = words.sublist(0, count).join(' ');
      var cut = prefix.lastIndexOf(' ', 220);
      if (cut <= 80) cut = 220;
      // لا قصّ داخل زوج سوروجيت فيفسد المقتطف المعروض.
      final unit = prefix.codeUnitAt(cut - 1);
      if (unit >= 0xD800 && unit <= 0xDBFF) cut--;
      return '${prefix.substring(0, cut)}…';
    }
    final start = matchWord - 8 < 0 ? 0 : matchWord - 8;
    var end = matchWord + 22;
    final hasMore = wordAt(end) != null;
    if (!hasMore) end = words.length;
    final window = words.sublist(start, end).join(' ');
    return '${start > 0 ? '…' : ''}$window${hasMore ? '…' : ''}';
  }

  // ---- بناء المداخل من كل مصدر ----

  static Iterable<SearchEntry> _quranEntries(quran.QuranData data) sync* {
    for (final surah in data.surahs) {
      yield SearchEntry(
        source: SearchSource.quran,
        ref: 'quran:surah:${surah.number}',
        title: 'سورة ${surah.name}',
        location:
            'سورة رقم ${surah.number} — ${surah.typeLabel} — '
            '${surah.ayahCount} آية',
        displayText:
            'سورة ${surah.name} — ${surah.typeLabel} — '
            '${surah.ayahCount} آية',
        searchTitle: 'سورة ${surah.name}',
        searchBody:
            '${surah.name} ${surah.transliteration} ${surah.englishName} '
            '${surah.typeLabel} سورة ${surah.number}',
        surahNumber: surah.number,
      );
      for (var i = 0; i < surah.verses.length; i++) {
        final ayah = i + 1;
        yield SearchEntry(
          source: SearchSource.quran,
          ref: 'quran:${surah.number}:$ayah',
          title: 'سورة ${surah.name} — الآية $ayah',
          location:
              'الجزء ${data.juzOf(surah.number, ayah)} — '
              'صفحة المصحف ${data.pageOf(surah.number, ayah)}',
          displayText: surah.verses[i],
          // اسم السورة لا يدخل بحث الآية حتى لا تغرق 286 آية نتيجة
          // بحث اسم سورة؛ مدخل السورة نفسه يغطي ذلك.
          searchTitle: '',
          surahNumber: surah.number,
          ayahNumber: ayah,
        );
      }
    }
  }

  static Iterable<SearchEntry> _tafsirEntries(
    tafsir.TafsirData data,
    quran.QuranData? quranData,
  ) sync* {
    for (var surah = 1; surah <= data.surahCount; surah++) {
      final verses = data.surahTafsir(surah);
      // مصحف أقصر من التفسير (مقطوع/مصغر) لا ينهار به بناء
      // الفهرس كله: ما خارج المصحف يُفهرس بلا اسم/جزء/صفحة
      // مختلقة، كما لو غاب المصحف أصلًا.
      final quranSurah = (quranData != null && surah <= quranData.surahs.length)
          ? quranData.surah(surah)
          : null;
      final name = quranSurah?.name;
      for (var i = 0; i < verses.length; i++) {
        final ayah = i + 1;
        final located = quranSurah != null && ayah <= quranSurah.ayahCount;
        yield SearchEntry(
          source: SearchSource.tafsir,
          ref: 'tafsir:$surah:$ayah',
          title: name == null
              ? 'تفسير سورة رقم $surah — الآية $ayah'
              : 'تفسير سورة $name — الآية $ayah',
          location: !located
              ? 'التفسير الميسر — سورة $surah آية $ayah'
              : 'التفسير الميسر — الجزء ${quranData!.juzOf(surah, ayah)} — '
                    'صفحة المصحف ${quranData.pageOf(surah, ayah)}',
          displayText: verses[i],
          searchTitle: '',
          attribution: data.source.attribution,
          surahNumber: surah,
          ayahNumber: ayah,
        );
      }
    }
  }

  static Iterable<SearchEntry> _hadithEntries(hadith.HadithData data) sync* {
    for (final category in data.categories) {
      yield SearchEntry(
        source: SearchSource.hadith,
        ref: 'hadith:category:${category.id}',
        title: category.title,
        location: 'مجموعة حديث — ${category.items.length} حديثًا',
        displayText: category.title,
        searchBody: '${category.title} ${category.sourceName ?? ''}',
        attribution: data.attribution,
      );
      for (final item in category.items) {
        final reference = item.referenceBook != null
            ? ' — مرجع المصدر: كتاب ${item.referenceBook}'
                  '${item.referenceHadith != null ? ' حديث ${item.referenceHadith}' : ''}'
            : '';
        yield SearchEntry(
          source: SearchSource.hadith,
          ref: 'hadith:${item.id}',
          title: '${category.title} — حديث رقم ${item.number}',
          location: '${category.title}$reference',
          // فواصل `<br>` في نص المصدر أسطر عرض لا حروف تُطبع
          // أو تُبحث ككلمة «br» (انظر Hadith.displayText).
          displayText: item.displayText,
          searchTitle: '',
          searchBody:
              'حديث رقم ${item.number} ${item.number} ${item.displayText}',
          attribution: data.attribution,
        );
      }
    }
  }

  static Iterable<SearchEntry> _adhkarEntries(adhkar.AdhkarData data) sync* {
    for (final category in data.categories) {
      yield SearchEntry(
        source: SearchSource.adhkar,
        ref: 'adhkar:category:${category.id}',
        title: category.title,
        location: 'فئة أذكار — ${category.items.length} ذكرًا',
        displayText: category.title,
        attribution: data.attribution,
      );
      for (final item in category.items) {
        yield SearchEntry(
          source: SearchSource.adhkar,
          ref: 'adhkar:${item.id}',
          title: category.title,
          location:
              '${category.title}'
              '${item.reference != null ? ' — ${item.reference}' : ''}'
              ' — التكرار ×${item.repeat}',
          displayText: item.text,
          fullText: item.note == null
              ? item.text
              : '${item.text}\n\n${item.note}',
          searchTitle: '',
          searchBody: '${item.text} ${item.note ?? ''} ${item.reference ?? ''}',
          attribution: data.attribution,
        );
      }
    }
  }

  static Iterable<SearchEntry> _knowledgeEntries(
    knowledge.KnowledgeData data,
  ) sync* {
    for (final section in data.sections) {
      // إغلاق آمن: قسم «قيد المراجعة» لا يُفهرس ولا يظهر في بحث.
      if (!section.isAvailable) continue;
      yield SearchEntry(
        source: SearchSource.knowledge,
        ref: 'knowledge:section:${section.id}',
        title: section.title,
        location:
            'قسم معرفة — ${section.items.length} مدخلًا'
            '${section.subtitle != null ? ' — ${section.subtitle}' : ''}',
        displayText: section.subtitle ?? section.title,
        searchBody: '${section.title} ${section.subtitle ?? ''}',
        attribution: section.attribution,
      );
      for (final item in section.items) {
        yield SearchEntry(
          source: SearchSource.knowledge,
          ref: 'knowledge:${item.id}',
          title: item.title,
          location:
              '${section.title}'
              '${item.reference != null ? ' — ${item.reference}' : ''}',
          displayText: item.text,
          fullText: item.note == null
              ? item.text
              : '${item.text}\n\n${item.note}',
          searchBody:
              '${item.text} ${item.subtitle ?? ''} '
              '${item.note ?? ''} ${item.reference ?? ''}',
          attribution: section.attribution,
        );
      }
    }
  }

  static Iterable<SearchEntry> _tajweedEntries(tajweed.TajweedData data) sync* {
    for (final lesson in data.lessons) {
      yield SearchEntry(
        source: SearchSource.tajweed,
        ref: 'tajweed:lesson:${lesson.id}',
        title: lesson.title,
        location:
            'درس تجويد — مستوى ${lesson.level.labelAr} — '
            '${lesson.minutes} دقيقة',
        displayText: lesson.summary,
        searchBody:
            '${lesson.summary} '
            '${lesson.errorTypes.map((t) => t.labelAr).join(' ')} '
            '${lesson.exercises.map((e) => '${e.question} ${e.explanation}').join(' ')}',
        attribution: data.attribution,
      );
      for (var i = 0; i < lesson.sections.length; i++) {
        final section = lesson.sections[i];
        yield SearchEntry(
          source: SearchSource.tajweed,
          ref: 'tajweed:section:${lesson.id}:$i',
          title: lesson.title,
          location:
              'درس ${lesson.title} — قسم ${section.title} — '
              'مستوى ${lesson.level.labelAr}',
          displayText: section.body,
          fullText: section.letters == null
              ? section.body
              : '${section.body}\n\nحروف الحكم: ${section.letters}',
          searchTitle: section.title,
          searchBody:
              '${section.body} ${section.letters ?? ''} '
              '${section.examples.map((e) => '${e.focus} ${e.note}').join(' ')}',
          attribution: data.attribution,
        );
      }
    }
  }
}
