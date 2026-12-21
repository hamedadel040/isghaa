// SPDX-License-Identifier: AGPL-3.0-or-later
// تصدير تقرير تقدم PDF محلي بالكامل ل«إصغاء» — للعائلة أو المعلم.
//
// لماذا مولّد PDF مكتوب هنا بدل حزمة جاهزة؟
// - لا حزمة PDF/مشاركة في المشروع، وإضافة حزمة عامة لا تحل العربية:
//   حزم PDF الشائعة ترسم الحروف بلا تشكيل سياقي (init/medi/fina)
//   وبلا ترتيب ثنائي الاتجاه، فتخرج العربية مفككة معكوسة.
// - الخط المضمّن أصلًا في التطبيق AmiriQuran (SIL OFL 1.1، انظر
//   assets/fonts/SOURCE.md) لا يحمل أشكال العرض (presentation
//   forms)، لكن جداول GSUB فيه تحمل أشكال init/medi/fina الحقيقية.
//   هذا الملف يقرأ تلك الجداول من ملف الخط نفسه وقت التشغيل،
//   ويشكّل العربية بقواعد الالتحام، ويرتّب المقاطع RTL/LTR،
//   ويضمّن الخط كاملًا في PDF (fsType=0 يسمح بالتضمين، وOFL
//   تسمح بتضمينه في المستندات) مع خريطة ToUnicode حتى يبقى
//   النص قابلًا للاستخراج والبحث.
// - كل شيء على الجهاز: لا خادم، لا رفع بيانات، لا حزمة جديدة.
//
// حدود صادقة:
// - التشكيل يغطي الحروف العربية الأساسية وعلامات التشكيل الشائعة
//   والكشيدة، بلا روابط سياقية متقدمة (rlig) مثل لام-ألف المركبة
//   في أميري؛ تظهر لام مبتدئة + ألف منتهية متصلتين بصريًا.
// - مواضع علامات التشكيل تقريبية (بلا GPOS mark anchors)؛ نص
//   التقرير نفسه بلا تشكيل، والأسماء المشكولة قد تنزاح علاماتها
//   قليلًا عن موضعها المثالي.
// - حرف خارج تغطية الخط (مثل پ/چ/گ/ڤ أو رمز تعبيري في اسم) يظهر
//   «؟» في الصفحة، لكن خريطة ToUnicode تحفظ الحرف الأصلي عند
//   استخراج النص، فلا تضيع المعلومة.
// - الأرقام عربية مشرقية (٠١٢٣) كما في واجهة التطبيق العربية.

import 'dart:io' show ZLibEncoder;
import 'dart:math' as math;
import 'dart:typed_data';

import 'family.dart' show FamilyState;
import 'stats.dart';

/// أرقام عربية مشرقية كما في واجهة التطبيق.
String pdfArabicDigits(Object value) {
  const arabic = ['٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'];
  return '$value'.replaceAllMapped(
    RegExp(r'[0-9]'),
    (m) => arabic[int.parse(m.group(0)!)],
  );
}

String _dateLabel(DateTime date) =>
    pdfArabicDigits('${date.day}/${date.month}/${date.year}');

// ---------------------------------------------------------------------------
// قراءة خط TrueType: cmap + GSUB (init/medi/fina) + عروض hmtx + مقاييس.
// ---------------------------------------------------------------------------

class _Reader {
  _Reader(this.bytes);

  final Uint8List bytes;

  int u16(int offset) => (bytes[offset] << 8) | bytes[offset + 1];
  int i16(int offset) {
    final v = u16(offset);
    return v >= 0x8000 ? v - 0x10000 : v;
  }

  int u32(int offset) =>
      (bytes[offset] << 24) |
      (bytes[offset + 1] << 16) |
      (bytes[offset + 2] << 8) |
      bytes[offset + 3];
}

/// خط عربي مقروء من ملف TTF مضمّن، جاهز للتشكيل والتضمين في PDF.
class PdfArabicFont {
  PdfArabicFont._(
    this.bytes, {
    required this.unitsPerEm,
    required this.ascent,
    required this.descent,
    required this.capHeight,
    required this.bbox,
    required this.numGlyphs,
    required this._cmap,
    required this._advances,
    required this._initialForms,
    required this._medialForms,
    required this._finalForms,
  });

  /// بايتات ملف الخط كاملة كما ستُضمّن في PDF.
  final Uint8List bytes;
  final int unitsPerEm;
  final int ascent;
  final int descent;
  final int capHeight;

  /// [xMin, yMin, xMax, yMax] بوحدات الخط.
  final List<int> bbox;
  final int numGlyphs;

  final Map<int, int> _cmap;
  final List<int> _advances;
  final Map<int, List<int>> _initialForms;
  final Map<int, List<int>> _medialForms;
  final Map<int, List<int>> _finalForms;

  int? glyphForCodePoint(int codePoint) => _cmap[codePoint];

  int advanceOf(int glyphId) =>
      glyphId >= 0 && glyphId < _advances.length ? _advances[glyphId] : 0;

  /// أشكال الحرف السياقية من GSUB؛ null إن لم يعرفها الخط لهذا الحرف.
  List<int>? initialForm(int glyphId) => _initialForms[glyphId];
  List<int>? medialForm(int glyphId) => _medialForms[glyphId];
  List<int>? finalForm(int glyphId) => _finalForms[glyphId];

  factory PdfArabicFont.parse(Uint8List bytes) {
    final r = _Reader(bytes);
    if (bytes.length < 12) {
      throw const FormatException('font file too small');
    }
    final numTables = r.u16(4);
    final tables = <String, (int, int)>{};
    for (var i = 0; i < numTables; i++) {
      final record = 12 + i * 16;
      final tag = String.fromCharCodes(bytes.sublist(record, record + 4));
      tables[tag] = (r.u32(record + 8), r.u32(record + 12));
    }
    int tableOffset(String tag) {
      final table = tables[tag];
      if (table == null) throw FormatException('font missing $tag table');
      return table.$1;
    }

    final head = tableOffset('head');
    final unitsPerEm = r.u16(head + 18);
    final bbox = [
      r.i16(head + 36),
      r.i16(head + 38),
      r.i16(head + 40),
      r.i16(head + 42),
    ];
    final hhea = tableOffset('hhea');
    final ascent = r.i16(hhea + 4);
    final descent = r.i16(hhea + 6);
    final numberOfHMetrics = r.u16(hhea + 34);
    final maxp = tableOffset('maxp');
    final numGlyphs = r.u16(maxp + 4);
    var capHeight = (unitsPerEm * 0.65).round();
    final os2 = tables['OS/2'];
    if (os2 != null && os2.$2 >= 90) {
      final value = r.i16(os2.$1 + 88); // sCapHeight (OS/2 v2+)
      if (value > 0) capHeight = value;
    }

    final hmtx = tableOffset('hmtx');
    final advances = List<int>.filled(numGlyphs, 0);
    var lastAdvance = 0;
    for (var gid = 0; gid < numGlyphs; gid++) {
      if (gid < numberOfHMetrics) lastAdvance = r.u16(hmtx + gid * 4);
      advances[gid] = lastAdvance;
    }

    final cmap = _parseCmap(r, tableOffset('cmap'));
    final forms = _parseGsubForms(r, tables['GSUB']?.$1);

    return PdfArabicFont._(
      bytes,
      unitsPerEm: unitsPerEm,
      ascent: ascent,
      descent: descent,
      capHeight: capHeight,
      bbox: bbox,
      numGlyphs: numGlyphs,
      cmap: cmap,
      advances: advances,
      initialForms: forms.$1,
      medialForms: forms.$2,
      finalForms: forms.$3,
    );
  }

  /// cmap format 4 (منصة 3,1 أو 0,*) — ما يحمله AmiriQuran فعليًا.
  static Map<int, int> _parseCmap(_Reader r, int cmapOffset) {
    final numSubtables = r.u16(cmapOffset + 2);
    int? chosen;
    for (var i = 0; i < numSubtables; i++) {
      final record = cmapOffset + 4 + i * 8;
      final platform = r.u16(record);
      final encoding = r.u16(record + 2);
      final offset = cmapOffset + r.u32(record + 4);
      if (r.u16(offset) != 4) continue;
      if (platform == 3 && encoding == 1) {
        chosen = offset;
        break;
      }
      chosen ??= offset;
    }
    if (chosen == null) {
      throw const FormatException('font has no cmap format 4 subtable');
    }
    final sub = chosen;
    final segCount = r.u16(sub + 6) ~/ 2;
    final endCodes = sub + 14;
    final startCodes = endCodes + 2 * segCount + 2;
    final idDeltas = startCodes + 2 * segCount;
    final idRangeOffsets = idDeltas + 2 * segCount;
    final cmap = <int, int>{};
    for (var seg = 0; seg < segCount; seg++) {
      final end = r.u16(endCodes + seg * 2);
      final start = r.u16(startCodes + seg * 2);
      final delta = r.i16(idDeltas + seg * 2);
      final rangeOffset = r.u16(idRangeOffsets + seg * 2);
      if (start == 0xFFFF && end == 0xFFFF) continue;
      for (var cp = start; cp <= end; cp++) {
        final int gid;
        if (rangeOffset == 0) {
          gid = (cp + delta) & 0xFFFF;
        } else {
          final glyphIndexOffset =
              idRangeOffsets + seg * 2 + rangeOffset + (cp - start) * 2;
          final raw = r.u16(glyphIndexOffset);
          gid = raw == 0 ? 0 : (raw + delta) & 0xFFFF;
        }
        if (gid != 0) cmap[cp] = gid;
      }
    }
    return cmap;
  }

  /// خرائط init/medi/fina من GSUB: غليف أساسي -> غليفات الشكل.
  /// يدعم lookup type 1 (single) و2 (multiple) كما في AmiriQuran
  /// (النوع 2 بتسلسلات من غليف واحد عمليًا).
  static (Map<int, List<int>>, Map<int, List<int>>, Map<int, List<int>>)
  _parseGsubForms(_Reader r, int? gsubOffset) {
    final empty = <int, List<int>>{};
    if (gsubOffset == null) return (empty, empty, empty);
    final featureList = gsubOffset + r.u16(gsubOffset + 6);
    final lookupList = gsubOffset + r.u16(gsubOffset + 8);

    List<int> lookupOffsets(int index) {
      final count = r.u16(lookupList);
      if (index >= count) return const [];
      return [lookupList + r.u16(lookupList + 2 + index * 2)];
    }

    Map<int, List<int>> formsForFeature(String wantedTag) {
      final featureCount = r.u16(featureList);
      for (var i = 0; i < featureCount; i++) {
        final record = featureList + 2 + i * 6;
        final tag = String.fromCharCodes(r.bytes.sublist(record, record + 4));
        if (tag != wantedTag) continue;
        final feature = featureList + r.u16(record + 4);
        final lookupCount = r.u16(feature + 2);
        final result = <int, List<int>>{};
        for (var j = 0; j < lookupCount; j++) {
          final lookupIndex = r.u16(feature + 4 + j * 2);
          for (final lookup in lookupOffsets(lookupIndex)) {
            _readSubstitutionLookup(r, lookup, result);
          }
        }
        return result;
      }
      return {};
    }

    return (
      formsForFeature('init'),
      formsForFeature('medi'),
      formsForFeature('fina'),
    );
  }

  static void _readSubstitutionLookup(
    _Reader r,
    int lookup,
    Map<int, List<int>> into,
  ) {
    final type = r.u16(lookup);
    if (type != 1 && type != 2) return;
    final subtableCount = r.u16(lookup + 4);
    for (var i = 0; i < subtableCount; i++) {
      final sub = lookup + r.u16(lookup + 6 + i * 2);
      final format = r.u16(sub);
      final coverage = _readCoverage(r, sub + r.u16(sub + 2));
      if (type == 1 && format == 1) {
        final delta = r.i16(sub + 4);
        for (final gid in coverage) {
          into[gid] = [(gid + delta) & 0xFFFF];
        }
      } else if (type == 1 && format == 2) {
        final count = r.u16(sub + 4);
        for (var j = 0; j < count && j < coverage.length; j++) {
          into[coverage[j]] = [r.u16(sub + 6 + j * 2)];
        }
      } else if (type == 2 && format == 1) {
        final sequenceCount = r.u16(sub + 4);
        for (var j = 0; j < sequenceCount && j < coverage.length; j++) {
          final sequence = sub + r.u16(sub + 6 + j * 2);
          final glyphCount = r.u16(sequence);
          into[coverage[j]] = [
            for (var k = 0; k < glyphCount; k++) r.u16(sequence + 2 + k * 2),
          ];
        }
      }
    }
  }

  static List<int> _readCoverage(_Reader r, int coverage) {
    final format = r.u16(coverage);
    final glyphs = <int>[];
    if (format == 1) {
      final count = r.u16(coverage + 2);
      for (var i = 0; i < count; i++) {
        glyphs.add(r.u16(coverage + 4 + i * 2));
      }
    } else if (format == 2) {
      final rangeCount = r.u16(coverage + 2);
      for (var i = 0; i < rangeCount; i++) {
        final record = coverage + 4 + i * 6;
        final start = r.u16(record);
        final end = r.u16(record + 2);
        for (var gid = start; gid <= end; gid++) {
          glyphs.add(gid);
        }
      }
    }
    return glyphs;
  }
}

// ---------------------------------------------------------------------------
// تشكيل عربي + ترتيب ثنائي اتجاه مبسّط لفقرة RTL واحدة.
// ---------------------------------------------------------------------------

enum _Joining { dual, right, nonJoining, joinCausing, transparent }

_Joining _joiningOf(int cp) {
  // علامات تشكيل: شفافة لقواعد الالتحام.
  if ((cp >= 0x064B && cp <= 0x065F) ||
      cp == 0x0670 ||
      (cp >= 0x06D6 && cp <= 0x06ED)) {
    return _Joining.transparent;
  }
  if (cp == 0x0640 || cp == 0x200D) return _Joining.joinCausing; // كشيدة/ZWJ
  if (cp == 0x200C) return _Joining.nonJoining; // ZWNJ يقطع الالتحام
  // تلتحم بما قبلها فقط (لا تمدّ لما بعدها).
  const right = {
    0x0622, 0x0623, 0x0624, 0x0625, 0x0627, 0x0629, 0x062F, 0x0630, //
    0x0631, 0x0632, 0x0648, 0x0649, 0x0671, 0x0672, 0x0673, 0x0675,
    0x0676, 0x0677, 0x0688, 0x0689, 0x068A, 0x068B, 0x068C, 0x068D,
    0x068E, 0x068F, 0x0690, 0x0691, 0x0692, 0x0693, 0x0694, 0x0695,
    0x0696, 0x0697, 0x0698, 0x0699, 0x06C0, 0x06C1, 0x06C2, 0x06C3,
    0x06C4, 0x06C5, 0x06C6, 0x06C7, 0x06C8, 0x06C9, 0x06CA, 0x06CB,
    0x06CD, 0x06CE, 0x06CF, 0x06D2, 0x06D3, 0x06D5, 0x06EE, 0x06EF,
  };
  if (right.contains(cp)) return _Joining.right;
  if (cp == 0x0621) return _Joining.nonJoining; // همزة مفردة
  return _Joining.dual;
}

bool _isArabicLetter(int cp) =>
    (cp >= 0x0621 && cp <= 0x064A) ||
    (cp >= 0x066E && cp <= 0x06D5) ||
    (cp >= 0x06FA && cp <= 0x06FC) ||
    cp == 0x06FF;

bool _isMark(int cp) => _joiningOf(cp) == _Joining.transparent;

bool _isDigit(int cp) =>
    (cp >= 0x0030 && cp <= 0x0039) ||
    (cp >= 0x0660 && cp <= 0x0669) ||
    (cp >= 0x06F0 && cp <= 0x06F9);

bool _isLatin(int cp) =>
    (cp >= 0x0041 && cp <= 0x005A) ||
    (cp >= 0x0061 && cp <= 0x007A) ||
    (cp >= 0x00C0 && cp <= 0x024F);

/// غليف واحد في ترتيبه البصري (من اليسار إلى اليمين كما يُرسم).
class PdfGlyph {
  const PdfGlyph({
    required this.glyphId,
    required this.codePoint,
    required this.advanceUnits,
    this.isMark = false,
    this.clusterAdvanceUnits = 0,
  });

  final int glyphId;

  /// الحرف الأصلي لخريطة ToUnicode (استخراج النص).
  final int codePoint;
  final int advanceUnits;

  /// علامة تشكيل: تُرسم فوق حرفها بلا تقدم.
  final bool isMark;

  /// عرض حرف الأساس الذي تنتمي إليه العلامة (لإرجاع القلم فوقه).
  final int clusterAdvanceUnits;
}

enum _RunClass { arabic, ltr, neutral }

_RunClass _classOf(int cp) {
  if (_isArabicLetter(cp) || _isMark(cp) || cp == 0x0640) {
    return _RunClass.arabic;
  }
  if (_isDigit(cp) || _isLatin(cp)) return _RunClass.ltr;
  return _RunClass.neutral;
}

/// تشكيل سطر RTL واحد وإرجاع غليفاته بترتيب الرسم البصري.
///
/// مقاطع عربية تُشكّل وتُعكس، ومقاطع أرقام/لاتيني تبقى LTR داخل
/// موضعها، والمحايدات (مسافات/ترقيم) تُحسم باتجاه الفقرة أو
/// بجيرانها، والأقواس في السياق العربي تُعكَس صورتها (mirroring).
List<PdfGlyph> layoutPdfRtlLine(PdfArabicFont font, String text) {
  final codePoints = text.runes.toList();
  if (codePoints.isEmpty) return const [];

  // مقاطع أولية، مع ضمّ محايدات داخلية بين رقمين/حرفين لاتينيين
  // (١٩/١٢/٢٠٢٦ و١.٥ تبقى وحدة LTR واحدة).
  final runs = <(_RunClass, List<int>)>[];
  for (final cp in codePoints) {
    final cls = _classOf(cp);
    if (runs.isNotEmpty && runs.last.$1 == cls) {
      runs.last.$2.add(cp);
    } else {
      runs.add((cls, [cp]));
    }
  }
  for (var i = 1; i + 1 < runs.length; i++) {
    if (runs[i].$1 != _RunClass.neutral) continue;
    if (runs[i - 1].$1 == _RunClass.ltr && runs[i + 1].$1 == _RunClass.ltr) {
      final neutral = runs[i].$2;
      // مسافة بين رقمين تفصل ولا تضمّ؛ علامات داخلية فقط.
      if (!neutral.contains(0x20)) {
        runs[i - 1].$2.addAll(neutral);
        runs[i - 1].$2.addAll(runs[i + 1].$2);
        runs.removeRange(i, i + 2);
        i--;
      }
    }
  }
  // حسم المحايدات: بين متماثلين تأخذ اتجاههما، وإلا اتجاه الفقرة.
  final resolved = <(_RunClass, List<int>)>[];
  for (var i = 0; i < runs.length; i++) {
    var cls = runs[i].$1;
    if (cls == _RunClass.neutral) {
      final before = i > 0 ? runs[i - 1].$1 : _RunClass.arabic;
      final after = i + 1 < runs.length ? runs[i + 1].$1 : _RunClass.arabic;
      cls = before == after && before != _RunClass.neutral
          ? before
          : _RunClass.arabic;
    }
    if (resolved.isNotEmpty && resolved.last.$1 == cls) {
      resolved.last.$2.addAll(runs[i].$2);
    } else {
      resolved.add((cls, [...runs[i].$2]));
    }
  }

  final glyphs = <PdfGlyph>[];
  for (final run in resolved.reversed) {
    if (run.$1 == _RunClass.ltr) {
      glyphs.addAll(_ltrGlyphs(font, run.$2));
    } else {
      glyphs.addAll(_arabicGlyphsVisual(font, run.$2));
    }
  }
  return glyphs;
}

PdfGlyph _glyphFor(PdfArabicFont font, int codePoint, {int? glyphId}) {
  final gid = glyphId ?? font.glyphForCodePoint(codePoint);
  if (gid == null) {
    // خارج تغطية الخط: «؟» بصريًا، والأصل محفوظ في ToUnicode.
    final fallback = font.glyphForCodePoint(0x061F) ?? 0;
    return PdfGlyph(
      glyphId: fallback,
      codePoint: codePoint,
      advanceUnits: font.advanceOf(fallback),
    );
  }
  return PdfGlyph(
    glyphId: gid,
    codePoint: codePoint,
    advanceUnits: font.advanceOf(gid),
  );
}

List<PdfGlyph> _ltrGlyphs(PdfArabicFont font, List<int> codePoints) => [
  for (final cp in codePoints) _glyphFor(font, cp),
];

const _mirrored = {
  0x28: 0x29, 0x29: 0x28, // ( )
  0x5B: 0x5D, 0x5D: 0x5B, // [ ]
  0x7B: 0x7D, 0x7D: 0x7B, // { }
  0x3C: 0x3E, 0x3E: 0x3C, // < >
};

/// تشكيل مقطع عربي (مع محايداته) وإرجاعه بترتيب بصري معكوس،
/// مع بقاء كل حرف وعلاماته عنقودًا واحدًا.
List<PdfGlyph> _arabicGlyphsVisual(PdfArabicFont font, List<int> codePoints) {
  // عناقيد منطقية: حرف أساس + علاماته التالية.
  final clusters = <List<PdfGlyph>>[];
  // مواضع الحروف العربية في العناقيد لحساب الالتحام.
  final joining = <_Joining?>[]; // لكل عنقود: نوع التحام أساسه أو null

  int? prevJoiningIndex(int before) {
    for (var i = before - 1; i >= 0; i--) {
      if (joining[i] != null) return i;
    }
    return null;
  }

  // نمرّ أولًا بجمع العناقيد الخام (حرف + علامات) دون اختيار الشكل.
  final rawClusters = <List<int>>[];
  for (final cp in codePoints) {
    if (_isMark(cp) && rawClusters.isNotEmpty) {
      rawClusters.last.add(cp);
    } else {
      rawClusters.add([cp]);
    }
  }
  for (final cluster in rawClusters) {
    final base = cluster.first;
    joining.add(
      _isArabicLetter(base) ||
              base == 0x0640 ||
              base == 0x200D ||
              base == 0x200C
          ? _joiningOf(base)
          : null,
    );
  }

  for (var i = 0; i < rawClusters.length; i++) {
    final cluster = rawClusters[i];
    final base = cluster.first;
    final glyphs = <PdfGlyph>[];
    if (joining[i] != null && base != 0x200D && base != 0x200C) {
      final prevIndex = prevJoiningIndex(i);
      final prev = prevIndex == null ? null : joining[prevIndex];
      _Joining? next;
      for (var j = i + 1; j < joining.length; j++) {
        if (joining[j] != null) {
          next = joining[j];
          break;
        }
      }
      final self = joining[i]!;
      final joinsPrev =
          (prev == _Joining.dual || prev == _Joining.joinCausing) &&
          (self == _Joining.dual ||
              self == _Joining.right ||
              self == _Joining.joinCausing);
      final joinsNext =
          (self == _Joining.dual || self == _Joining.joinCausing) &&
          (next == _Joining.dual ||
              next == _Joining.right ||
              next == _Joining.joinCausing);
      final baseGid = font.glyphForCodePoint(base);
      List<int>? form;
      if (baseGid != null) {
        form = switch ((joinsPrev, joinsNext)) {
          (true, true) => font.medialForm(baseGid),
          (true, false) => font.finalForm(baseGid),
          (false, true) => font.initialForm(baseGid),
          (false, false) => null,
        };
      }
      if (form != null && form.isNotEmpty) {
        for (final gid in form) {
          glyphs.add(_glyphFor(font, base, glyphId: gid));
        }
      } else {
        glyphs.add(_glyphFor(font, base));
      }
    } else if (base == 0x200D || base == 0x200C) {
      // غير مرئي: لا غليف، لكنه أثّر في الالتحام أعلاه.
    } else {
      glyphs.add(_glyphFor(font, _mirrored[base] ?? base));
      // ToUnicode يجب أن يحمل القوس الأصلي لا صورته المعكوسة.
      if (_mirrored.containsKey(base)) {
        final drawn = glyphs.removeLast();
        glyphs.add(
          PdfGlyph(
            glyphId: drawn.glyphId,
            codePoint: base,
            advanceUnits: drawn.advanceUnits,
          ),
        );
      }
    }
    final clusterAdvance = glyphs.fold(0, (sum, g) => sum + g.advanceUnits);
    for (final mark in cluster.skip(1)) {
      final markGlyph = _glyphFor(font, mark);
      glyphs.add(
        PdfGlyph(
          glyphId: markGlyph.glyphId,
          codePoint: mark,
          advanceUnits: 0,
          isMark: true,
          clusterAdvanceUnits: clusterAdvance,
        ),
      );
    }
    clusters.add(glyphs);
  }
  return [for (final cluster in clusters.reversed) ...cluster];
}

/// عرض سطر مشكّل بوحدات الخط.
int pdfLineWidthUnits(List<PdfGlyph> glyphs) =>
    glyphs.fold(0, (sum, g) => sum + (g.isMark ? 0 : g.advanceUnits));

// ---------------------------------------------------------------------------
// محتوى التقرير: أرقام حقيقية من البيانات المحلية فقط، وغياب البيانات
// يُقال صراحة ولا يُخترع رقم مكانه.
// ---------------------------------------------------------------------------

enum _BlockKind { title, subtitle, heading, body, small, rule, spacer, chart }

class _Block {
  const _Block(this.kind, [this.text = '', this.buckets = const []]);

  final _BlockKind kind;
  final String text;
  final List<StatsBucket> buckets;
}

/// اسم فرد عائلة كما يظهر في PDF: بلا محارف تحكم أو اتجاه خادعة
/// أو أسطر جديدة قد تشوّه التخطيط أو تخفي نصًا.
String _sanitizeName(String name) => name
    .replaceAll(RegExp(r'[\x00-\x1F\x7F\u202A-\u202E\u2066-\u2069\uFEFF]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// كتل التقرير مرتبة كما تظهر في PDF.
List<_Block> _reportBlocks({
  required StatsData data,
  required StatsPeriod period,
  required DateTime today,
  required DateTime generatedAt,
  FamilyState? family,
  bool includeFamily = false,
}) {
  final report = buildStatsReport(data.events, period: period, today: today);
  final snapshot = data.snapshot;
  final streak = statsStreakDays(data.events, today);
  final totals = report.totals;

  // حدث صفري وحده ليس نشاطًا في الفترة (كما في مجاميع stats.dart).
  bool hasKindInPeriod(StatsKind kind) => data.events.any(
    (e) =>
        e.kind == kind &&
        !e.isZero &&
        !e.date.isBefore(report.start) &&
        !e.date.isAfter(report.end),
  );

  // نسبة موجبة صغيرة لا تُقرَّب إلى «٠ بالمئة» بجانب عدد موجب.
  String percentLabel(double fraction) {
    final rounded = (fraction * 100).round();
    return rounded == 0 && fraction > 0
        ? 'أقل من ${pdfArabicDigits(1)} بالمئة'
        : '${pdfArabicDigits(rounded)} بالمئة';
  }

  final blocks = <_Block>[
    const _Block(_BlockKind.title, 'تقرير تقدم الحفظ والمراجعة'),
    _Block(
      _BlockKind.subtitle,
      'إصغاء — أُنشئ هذا التقرير محليًا على الجهاز بتاريخ '
      '${_dateLabel(generatedAt)}، ولم تُرفع أي بيانات إلى خادم.',
    ),
    _Block(
      _BlockKind.body,
      'فترة التقرير: ${period.arabicLabel}، من ${_dateLabel(report.start)} '
      'إلى ${_dateLabel(report.end)}.',
    ),
    const _Block(_BlockKind.rule),
  ];

  final hasAnyData =
      snapshot.memorizedAyahs > 0 ||
      snapshot.bookmarks > 0 ||
      snapshot.wirdTotalDays > 0 ||
      data.hasDatedHistory ||
      (includeFamily && (family?.children.isNotEmpty ?? false));
  if (!hasAnyData) {
    blocks.add(
      const _Block(
        _BlockKind.body,
        'لا توجد بيانات تقدم محلية بعد: لم يُعلَّم أي محفوظ، ولا توجد '
        'خطة ورد أو نشاط مؤرخ. ابدأ الحفظ أو الورد وسيظهر تقدمك هنا '
        'في تقرير لاحق بأرقام حقيقية من جهازك.',
      ),
    );
  }

  // المحفوظ.
  blocks.add(const _Block(_BlockKind.heading, 'المحفوظ'));
  if (snapshot.memorizedAyahs > 0) {
    blocks.add(
      _Block(
        _BlockKind.body,
        'المحفوظ إجمالًا: ${pdfArabicDigits(snapshot.memorizedAyahs)} من '
        '${pdfArabicDigits(snapshot.totalAyahs)} آية '
        '(${percentLabel(snapshot.memorizedFraction)} من المصحف).',
      ),
    );
  } else {
    blocks.add(
      const _Block(
        _BlockKind.body,
        'المحفوظ إجمالًا: لا آيات معلَّمة محفوظة في البيانات المحلية بعد.',
      ),
    );
  }
  if (!data.hasDatedHistory) {
    blocks.add(
      const _Block(
        _BlockKind.body,
        'الحفظ الجديد في الفترة: لا نشاط مؤرخًا بعد، فلا يمكن حساب '
        'حفظ الفترة. ابدأ خطة حفظ أو سجّل جلسات ليظهر هنا.',
      ),
    );
  } else if (hasKindInPeriod(StatsKind.memorized)) {
    blocks.add(
      _Block(
        _BlockKind.body,
        'حفظ جديد في الفترة: ${pdfArabicDigits(totals.memorizedAyahs)} آية.',
      ),
    );
  } else {
    blocks.add(
      const _Block(
        _BlockKind.body,
        'حفظ جديد في الفترة: لا حفظ جديد مؤرخًا في هذه الفترة.',
      ),
    );
  }
  if (snapshot.bookmarks > 0) {
    blocks.add(
      _Block(
        _BlockKind.body,
        'إشارات مرجعية محفوظة: ${pdfArabicDigits(snapshot.bookmarks)}.',
      ),
    );
  }

  // الورد.
  blocks.add(const _Block(_BlockKind.heading, 'الورد'));
  if (snapshot.wirdTotalDays > 0) {
    blocks.add(
      _Block(
        _BlockKind.body,
        'خطة الورد (الختمة): أُنجز '
        '${pdfArabicDigits(snapshot.wirdCompletedDays)} من '
        '${pdfArabicDigits(snapshot.wirdTotalDays)} يومًا '
        '(${percentLabel(snapshot.wirdFraction)}). أيام الخطة بلا تواريخ إنجاز لكل يوم في البيانات '
        'المحلية، فهذا إجمالي لا تفصيل فترة.',
      ),
    );
  } else {
    blocks.add(
      const _Block(
        _BlockKind.body,
        'خطة الورد: لا توجد خطة ورد (ختمة) في البيانات المحلية بعد.',
      ),
    );
  }
  if (hasKindInPeriod(StatsKind.wird)) {
    blocks.add(
      _Block(
        _BlockKind.body,
        'ورد مؤرخ في الفترة: ${pdfArabicDigits(totals.wirdAyahs)} آية.',
      ),
    );
  } else {
    blocks.add(
      const _Block(
        _BlockKind.body,
        'ورد مؤرخ في الفترة: لا أحداث ورد مؤرخة في هذه الفترة.',
      ),
    );
  }

  // المراجعة والجلسات.
  blocks.add(const _Block(_BlockKind.heading, 'المراجعة والجلسات'));
  if (hasKindInPeriod(StatsKind.review)) {
    blocks.add(
      _Block(
        _BlockKind.body,
        'مراجعات الفترة (سبقي ومنزل): ${pdfArabicDigits(totals.reviews)} '
        'مرة، مجموعها ${pdfArabicDigits(totals.reviewAyahs)} آية.',
      ),
    );
  } else {
    blocks.add(
      const _Block(
        _BlockKind.body,
        'مراجعات الفترة: لا مراجعات مؤرخة في هذه الفترة.',
      ),
    );
  }
  if (hasKindInPeriod(StatsKind.session)) {
    blocks.add(
      _Block(
        _BlockKind.body,
        'جلسات إنجاز/تسميع مؤرخة في الفترة: '
        '${pdfArabicDigits(totals.sessions)} جلسة'
        '${totals.minutes > 0 ? '، مجموع مدتها المسجلة ${pdfArabicDigits(totals.minutes)} دقيقة' : ''}.',
      ),
    );
  } else {
    blocks.add(
      const _Block(
        _BlockKind.body,
        'جلسات الفترة: لا جلسات مؤرخة في هذه الفترة.',
      ),
    );
  }
  // الاختبارات والأذكار: الأولى مشتقة من سجل النتائج، والثانية
  // تكرارات عدّاد مسجلة محليًا؛ كلتاهما بلا عدّ مزدوج مع الآيات.
  blocks.add(const _Block(_BlockKind.heading, 'الاختبارات والأذكار'));
  if (hasKindInPeriod(StatsKind.quiz)) {
    blocks.add(
      _Block(
        _BlockKind.body,
        'اختبارات الفترة: ${pdfArabicDigits(totals.quizzes)} اختبارًا، '
        'صحيحها ${pdfArabicDigits(totals.quizCorrect)} من '
        '${pdfArabicDigits(totals.quizQuestions)} سؤالًا.',
      ),
    );
  } else {
    blocks.add(
      const _Block(
        _BlockKind.body,
        'اختبارات الفترة: لا اختبارات منتهية مؤرخة في هذه الفترة.',
      ),
    );
  }
  if (hasKindInPeriod(StatsKind.adhkar)) {
    blocks.add(
      _Block(
        _BlockKind.body,
        'أذكار الفترة: ${pdfArabicDigits(totals.adhkarRepetitions)} '
        'تكرارًا بعدّاد التطبيق، وفئات مكتملة '
        '${pdfArabicDigits(totals.adhkarCategories)}.',
      ),
    );
  } else {
    blocks.add(
      const _Block(
        _BlockKind.body,
        'أذكار الفترة: لا تكرارات مسجلة بعدّاد التطبيق في هذه الفترة.',
      ),
    );
  }
  if (data.hasDatedHistory) {
    blocks.add(
      _Block(
        _BlockKind.body,
        'أيام النشاط في الفترة: ${pdfArabicDigits(totals.activeDays)} من '
        '${pdfArabicDigits(period.days)} يومًا'
        '${streak > 0 ? '، والسلسلة الحالية ${pdfArabicDigits(streak)} يومًا متتاليًا' : ''}.',
      ),
    );
    final delta = report.totalAyahsDelta;
    blocks.add(
      _Block(
        _BlockKind.body,
        delta == null
            ? 'المقارنة بالفترة السابقة: لا بيانات في الفترة السابقة '
                  'المماثلة للمقارنة.'
            : 'مجموع آيات الفترة (حفظ وورد ومراجعة): '
                  '${pdfArabicDigits(totals.totalAyahs)} آية، '
                  '${delta == 0
                      ? 'مثل الفترة السابقة تمامًا'
                      : (delta * 100).round() == 0
                      // تغير حقيقي أصغر من نصف بالمئة لا يُعرض
                      // «أعلى بـ٠ بالمئة» ولا «مثلها تمامًا».
                      ? 'قريب جدًا من الفترة السابقة (تغير أقل من ${pdfArabicDigits(1)} بالمئة)'
                      : delta > 0
                      ? 'أعلى من الفترة السابقة بـ${pdfArabicDigits((delta * 100).round())} بالمئة'
                      : 'أقل من الفترة السابقة بـ${pdfArabicDigits((-delta * 100).round())} بالمئة'}.',
      ),
    );
    blocks.add(const _Block(_BlockKind.heading, 'تفصيل الفترة'));
    blocks.add(_Block(_BlockKind.chart, '', report.buckets));
    for (final bucket in report.buckets) {
      final range = bucket.start == bucket.end
          ? _dateLabel(bucket.start)
          : '${_dateLabel(bucket.start)} إلى ${_dateLabel(bucket.end)}';
      blocks.add(
        _Block(
          _BlockKind.body,
          '$range: حفظ ${pdfArabicDigits(bucket.totals.memorizedAyahs)}، '
          'ورد ${pdfArabicDigits(bucket.totals.wirdAyahs)}، '
          'مراجعة ${pdfArabicDigits(bucket.totals.reviewAyahs)} آية '
          '(${pdfArabicDigits(bucket.totals.reviews)} مرة)، '
          '${pdfArabicDigits(bucket.totals.sessions)} جلسة، '
          '${pdfArabicDigits(bucket.totals.quizzes)} اختبارًا، '
          '${pdfArabicDigits(bucket.totals.adhkarRepetitions)} تكرار ذكر.',
        ),
      );
    }
  }

  // الأخطاء المتكررة: لها سجل محلي محفوظ (error_stats.dart) لكنه
  // لا يدخل هذا التقرير؛ يُقال ذلك صراحة بدل ادعاء غياب السجل.
  blocks.add(const _Block(_BlockKind.heading, 'الأخطاء المتكررة'));
  blocks.add(
    const _Block(
      _BlockKind.body,
      'ملحوظات التسميع محفوظة محليًا في «إحصاءات ملحوظات التسميع» '
      'داخل التطبيق (من تحليل حقيقي لرواية حفص فقط وعلامات يدوية)، '
      'وهي غير مضمّنة في هذا التقرير. ملحوظات التصحيح بالذكاء '
      'الاصطناعي مساعدة للمراجعة لا بديل عن شيخ متقن.',
    ),
  );

  // العائلة: فقط بطلب صريح من المستخدم في حوار التصدير.
  if (includeFamily) {
    blocks.add(const _Block(_BlockKind.heading, 'تقدم أفراد العائلة'));
    final children = family?.childrenByProgress ?? const [];
    if (children.isEmpty) {
      blocks.add(
        const _Block(
          _BlockKind.body,
          'لا أبناء مسجلين في قسم العائلة على هذا الجهاز.',
        ),
      );
    } else {
      blocks.add(
        const _Block(
          _BlockKind.small,
          'الأرقام التالية كما أُدخلت في قسم العائلة على الجهاز، '
          'وليست قياسًا تلقائيًا من جلسات التسميع.',
        ),
      );
      for (final child in children) {
        final progress = child.progress;
        final wird = progress.wirdTargetAyahs > 0
            ? 'ورد اليوم ${pdfArabicDigits(progress.wirdDoneAyahs)} من '
                  '${pdfArabicDigits(progress.wirdTargetAyahs)} آية'
            : 'لا هدف ورد يومي مضبوط';
        blocks.add(
          _Block(
            _BlockKind.body,
            '${_sanitizeName(child.name)}: محفوظ '
            '${pdfArabicDigits(progress.memorizedAyahs)} آية '
            '(${percentLabel(progress.memorizedFraction)})، $wird، نقاط تشجيع '
            '${pdfArabicDigits(progress.points)}، آخر تحديث '
            '${_dateLabel(progress.updatedAt)}.',
          ),
        );
      }
    }
  }

  blocks.add(const _Block(_BlockKind.rule));
  blocks.add(
    const _Block(
      _BlockKind.small,
      'حدود البيانات: المحفوظ إجمالًا بلا تواريخ في الحفظ المحلي، '
      'فالسلسلة الزمنية تأتي من خطة الحفظ وسجل النشاط، والمحفوظ '
      'السابق لإنشاء خطة الحفظ يظهر كله في يوم إنشائها. هذا الملف '
      'غير مشفَّر؛ من يصله يستطيع قراءته، فأرسله فقط لمن تثق به.',
    ),
  );
  return blocks;
}

/// سطور التقرير النصية كما ستظهر في PDF (للاختبار والمعاينة).
/// سطور الرسم البياني ليست نصًا؛ تفصيل الفترات النصي يغطي أرقامها.
List<String> progressReportLines({
  required StatsData data,
  required StatsPeriod period,
  required DateTime today,
  DateTime? generatedAt,
  FamilyState? family,
  bool includeFamily = false,
}) => [
  for (final block in _reportBlocks(
    data: data,
    period: period,
    today: today,
    generatedAt: generatedAt ?? today,
    family: family,
    includeFamily: includeFamily,
  ))
    if (block.text.isNotEmpty) block.text,
];

// ---------------------------------------------------------------------------
// تخطيط الصفحات وكتابة PDF (A4، خط مضمّن، ToUnicode).
// ---------------------------------------------------------------------------

const _pageWidth = 595.28;
const _pageHeight = 841.89;
const _margin = 48.0;
const _contentWidth = _pageWidth - _margin * 2;

class _PlacedText {
  const _PlacedText(this.glyphs, this.fontSize, this.x, this.y, this.color);

  final List<PdfGlyph> glyphs;
  final double fontSize;

  /// يسار السطر البصري وخط أساسه (نقاط PDF، الأصل أسفل يسار).
  final double x;
  final double y;
  final (double, double, double) color;
}

class _PlacedRect {
  const _PlacedRect(this.x, this.y, this.width, this.height, this.color);

  final double x;
  final double y;
  final double width;
  final double height;
  final (double, double, double) color;
}

class _PageLayout {
  final texts = <_PlacedText>[];
  final rects = <_PlacedRect>[];
}

const _inkColor = (0.13, 0.16, 0.15);
const _headingColor = (0.05, 0.33, 0.18); // أخضر التطبيق العميق تقريبًا
const _mutedColor = (0.42, 0.45, 0.44);
const _barColor = (0.10, 0.45, 0.28);
const _ruleColor = (0.75, 0.80, 0.77);

(double, double, (double, double, double), bool) _styleFor(_BlockKind kind) =>
    switch (kind) {
      _BlockKind.title => (21, 38, _headingColor, true),
      _BlockKind.subtitle => (11.5, 23, _mutedColor, false),
      _BlockKind.heading => (15.5, 30, _headingColor, false),
      _BlockKind.body => (12.5, 25, _inkColor, false),
      _BlockKind.small => (10.5, 21, _mutedColor, false),
      _ => (12.5, 25, _inkColor, false),
    };

/// لفّ نص إلى أسطر بعرض المحتوى، بقياس الغليفات المشكّلة نفسها.
List<List<PdfGlyph>> _wrapText(
  PdfArabicFont font,
  String text,
  double fontSize,
) {
  final maxUnits = _contentWidth * font.unitsPerEm / fontSize;
  final spaceWidth = font.advanceOf(font.glyphForCodePoint(0x20) ?? 0);
  final lines = <List<PdfGlyph>>[];
  var current = <PdfGlyph>[];
  var currentWidth = 0;

  void flush() {
    if (current.isNotEmpty) lines.add(current);
    current = [];
    currentWidth = 0;
  }

  for (final word in text.split(' ')) {
    if (word.isEmpty) continue;
    var wordGlyphs = layoutPdfRtlLine(font, word);
    var wordWidth = pdfLineWidthUnits(wordGlyphs);
    // كلمة أطول من السطر (اسم طويل مثلًا): تُقسّم عند حد الغليفات
    // حتى لا تفيض عن الصفحة، مع بقاء ترتيبها البصري كما هو.
    while (wordWidth > maxUnits && wordGlyphs.length > 1) {
      flush();
      var take = 0;
      var width = 0;
      while (take < wordGlyphs.length &&
          width +
                  (wordGlyphs[take].isMark
                      ? 0
                      : wordGlyphs[take].advanceUnits) <=
              maxUnits) {
        width += wordGlyphs[take].isMark ? 0 : wordGlyphs[take].advanceUnits;
        take++;
      }
      if (take == 0) take = 1;
      lines.add(wordGlyphs.sublist(0, take));
      wordGlyphs = wordGlyphs.sublist(take);
      wordWidth = pdfLineWidthUnits(wordGlyphs);
    }
    final needed = current.isEmpty
        ? wordWidth
        : currentWidth + spaceWidth + wordWidth;
    if (needed > maxUnits && current.isNotEmpty) flush();
    if (current.isNotEmpty) {
      // الكلمة الجديدة لاحقة منطقيًا فتقع يسار ما قبلها بصريًا،
      // والمسافة بينهما. تشكيل كل كلمة وحدها صحيح لأن المسافة
      // تقطع الالتحام أصلًا.
      current = [...wordGlyphs, _glyphFor(font, 0x20), ...current];
      currentWidth += spaceWidth + wordWidth;
    } else {
      current = wordGlyphs;
      currentWidth = wordWidth;
    }
  }
  flush();
  return lines.isEmpty ? [const []] : lines;
}

List<_PageLayout> _layoutPages(PdfArabicFont font, List<_Block> blocks) {
  final pages = <_PageLayout>[_PageLayout()];
  var cursorY = _pageHeight - _margin; // أعلى المحتوى الحالي

  void newPage() {
    pages.add(_PageLayout());
    cursorY = _pageHeight - _margin;
  }

  void ensureSpace(double height) {
    if (cursorY - height < _margin + 28) newPage();
  }

  void placeText(
    List<PdfGlyph> glyphs,
    double fontSize,
    double lineHeight,
    (double, double, double) color, {
    bool centered = false,
  }) {
    ensureSpace(lineHeight);
    cursorY -= lineHeight;
    final widthPoints = pdfLineWidthUnits(glyphs) * fontSize / font.unitsPerEm;
    final x = centered
        ? (_pageWidth - widthPoints) / 2
        : _pageWidth - _margin - widthPoints;
    // خط الأساس أسفل قمة السطر بمقدار يليق بصعود أميري العالي.
    final baseline = cursorY + lineHeight * 0.32;
    pages.last.texts.add(_PlacedText(glyphs, fontSize, x, baseline, color));
  }

  for (final block in blocks) {
    switch (block.kind) {
      case _BlockKind.spacer:
        cursorY -= 8;
      case _BlockKind.rule:
        ensureSpace(16);
        cursorY -= 10;
        pages.last.rects.add(
          _PlacedRect(_margin, cursorY, _contentWidth, 0.8, _ruleColor),
        );
        cursorY -= 6;
      case _BlockKind.chart:
        final buckets = block.buckets;
        final maxTotal = buckets.fold(
          0,
          (m, b) => math.max(m, b.totals.totalAyahs),
        );
        if (maxTotal <= 0) {
          final (size, height, color, _) = _styleFor(_BlockKind.small);
          for (final line in _wrapText(
            font,
            'لا آيات مؤرخة في الفترة لرسمها.',
            size,
          )) {
            placeText(line, size, height, color);
          }
          break;
        }
        const rowHeight = 21.0;
        const labelWidth = 86.0;
        const valueWidth = 44.0;
        final barArea = _contentWidth - labelWidth - valueWidth;
        for (final bucket in buckets) {
          ensureSpace(rowHeight);
          cursorY -= rowHeight;
          final label = bucket.start == bucket.end
              ? pdfArabicDigits('${bucket.start.day}/${bucket.start.month}')
              : pdfArabicDigits(
                  '${bucket.start.day}/${bucket.start.month}–${bucket.end.day}/${bucket.end.month}',
                );
          final labelGlyphs = layoutPdfRtlLine(font, label);
          final labelWidthPoints =
              pdfLineWidthUnits(labelGlyphs) * 10.5 / font.unitsPerEm;
          pages.last.texts.add(
            _PlacedText(
              labelGlyphs,
              10.5,
              _pageWidth - _margin - labelWidthPoints,
              cursorY + 7,
              _mutedColor,
            ),
          );
          final barWidth = barArea * bucket.totals.totalAyahs / maxTotal;
          final barRight = _pageWidth - _margin - labelWidth;
          if (barWidth > 0) {
            pages.last.rects.add(
              _PlacedRect(
                barRight - barWidth,
                cursorY + 4,
                barWidth,
                11,
                _barColor,
              ),
            );
          }
          final valueGlyphs = layoutPdfRtlLine(
            font,
            pdfArabicDigits(bucket.totals.totalAyahs),
          );
          final valueWidthPoints =
              pdfLineWidthUnits(valueGlyphs) * 10.5 / font.unitsPerEm;
          pages.last.texts.add(
            _PlacedText(
              valueGlyphs,
              10.5,
              barRight - barWidth - 6 - valueWidthPoints,
              cursorY + 7,
              _inkColor,
            ),
          );
        }
        cursorY -= 6;
      case _BlockKind.title ||
          _BlockKind.subtitle ||
          _BlockKind.heading ||
          _BlockKind.body ||
          _BlockKind.small:
        final (size, height, color, centered) = _styleFor(block.kind);
        if (block.kind == _BlockKind.heading) {
          // عنوان لا يبقى وحيدًا أسفل صفحة: احجز له وللسطر التالي.
          ensureSpace(height * 2);
          cursorY -= 6;
        }
        for (final line in _wrapText(font, block.text, size)) {
          placeText(line, size, height, color, centered: centered);
        }
    }
  }
  return pages;
}

String _num(double value) {
  final fixed = value.toStringAsFixed(2);
  return fixed.endsWith('.00') ? fixed.substring(0, fixed.length - 3) : fixed;
}

String _colorOp((double, double, double) color) =>
    '${_num(color.$1)} ${_num(color.$2)} ${_num(color.$3)} rg';

/// سطر نص واحد كأمر PDF: غليفات بترتيب بصري مع إرجاع القلم فوق
/// الحرف لعلامات التشكيل عبر تعديلات TJ.
String _textLineOp(PdfArabicFont font, _PlacedText text) {
  final buffer = StringBuffer()
    ..write('BT /F1 ${_num(text.fontSize)} Tf ${_colorOp(text.color)} ')
    ..write('1 0 0 1 ${_num(text.x)} ${_num(text.y)} Tm [');
  var penUnits = 0;
  for (var i = 0; i < text.glyphs.length; i++) {
    final glyph = text.glyphs[i];
    buffer.write('<${glyph.glyphId.toRadixString(16).padLeft(4, '0')}>');
    penUnits += glyph.isMark ? 0 : glyph.advanceUnits;
    if (i + 1 < text.glyphs.length) {
      final next = text.glyphs[i + 1];
      // موضع الغليف التالي المطلوب: العلامة فوق حرفها (إرجاع بمقدار
      // عرض الحرف ثم توسيط تقريبي)، وغيرها عند القلم الحالي.
      final desired = next.isMark
          ? (glyph.isMark
                // علامة ثانية على الحرف نفسه: تبقى فوق موضع الأولى
                // لا تنزاح يسارًا مرة أخرى.
                ? penUnits
                : penUnits -
                      next.clusterAdvanceUnits +
                      next.clusterAdvanceUnits ~/ 3)
          : penUnits;
      final adjustment = (penUnits - desired) * 1000 ~/ font.unitsPerEm;
      if (adjustment != 0) buffer.write(' $adjustment ');
      penUnits = desired;
    }
  }
  buffer.write('] TJ ET\n');
  return buffer.toString();
}

Uint8List _flate(List<int> data) =>
    Uint8List.fromList(ZLibEncoder().convert(data));

String _utf16BeHex(String text) {
  final buffer = StringBuffer('<FEFF');
  for (final unit in text.codeUnits) {
    buffer.write(unit.toRadixString(16).padLeft(4, '0').toUpperCase());
  }
  buffer.write('>');
  return buffer.toString();
}

/// توليد PDF التقرير كاملًا في الذاكرة. [fontBytes] بايتات
/// AmiriQuran.ttf المضمّنة في التطبيق.
Uint8List buildProgressReportPdf({
  required Uint8List fontBytes,
  required StatsData data,
  required StatsPeriod period,
  required DateTime today,
  DateTime? generatedAt,
  FamilyState? family,
  bool includeFamily = false,
}) {
  final font = PdfArabicFont.parse(fontBytes);
  final blocks = _reportBlocks(
    data: data,
    period: period,
    today: today,
    generatedAt: generatedAt ?? today,
    family: family,
    includeFamily: includeFamily,
  );
  final pages = _layoutPages(font, blocks);

  // تذييل كل صفحة بعد معرفة العدد الكلي.
  for (var i = 0; i < pages.length; i++) {
    final footer =
        'إصغاء — تقرير محلي · صفحة '
        '${pdfArabicDigits(i + 1)} من ${pdfArabicDigits(pages.length)}';
    final glyphs = layoutPdfRtlLine(font, footer);
    final width = pdfLineWidthUnits(glyphs) * 9.5 / font.unitsPerEm;
    pages[i].texts.add(
      _PlacedText(
        glyphs,
        9.5,
        (_pageWidth - width) / 2,
        _margin - 18,
        _mutedColor,
      ),
    );
    pages[i].rects.add(
      _PlacedRect(_margin, _margin - 8, _contentWidth, 0.6, _ruleColor),
    );
  }

  // الغليفات المستعملة لعروض /W وخريطة ToUnicode.
  final usedGlyphs = <int, int>{}; // gid -> codePoint
  for (final page in pages) {
    for (final text in page.texts) {
      for (final glyph in text.glyphs) {
        usedGlyphs[glyph.glyphId] = glyph.codePoint;
      }
    }
  }

  // ترقيم الكائنات: 1 كتالوج، 2 صفحات، 3 خط Type0، 4 CIDFont،
  // 5 واصف الخط، 6 ملف الخط، 7 ToUnicode، ثم لكل صفحة كائنان،
  // وأخيرًا معلومات المستند.
  const catalogId = 1;
  const pagesId = 2;
  const fontId = 3;
  const cidFontId = 4;
  const descriptorId = 5;
  const fontFileId = 6;
  const toUnicodeId = 7;
  final firstPageId = 8;
  final infoId = firstPageId + pages.length * 2;
  final objectCount = infoId;

  final objects = <int, List<int>>{};
  void addObject(int id, String body) => objects[id] = body.codeUnits;
  void addStreamObject(int id, String dict, List<int> stream) {
    objects[id] = [
      ...'<< $dict /Length ${stream.length} >>\nstream\n'.codeUnits,
      ...stream,
      ...'\nendstream'.codeUnits,
    ];
  }

  final pageIds = [for (var i = 0; i < pages.length; i++) firstPageId + i * 2];
  addObject(catalogId, '<< /Type /Catalog /Pages $pagesId 0 R /Lang (ar) >>');
  addObject(
    pagesId,
    '<< /Type /Pages /Kids [${pageIds.map((id) => '$id 0 R').join(' ')}] '
    '/Count ${pages.length} >>',
  );
  addObject(
    fontId,
    '<< /Type /Font /Subtype /Type0 /BaseFont /AmiriQuran '
    '/Encoding /Identity-H /DescendantFonts [$cidFontId 0 R] '
    '/ToUnicode $toUnicodeId 0 R >>',
  );
  final sortedGids = usedGlyphs.keys.toList()..sort();
  final widths = [
    for (final gid in sortedGids)
      '$gid [${font.advanceOf(gid) * 1000 ~/ font.unitsPerEm}]',
  ].join(' ');
  addObject(
    cidFontId,
    '<< /Type /Font /Subtype /CIDFontType2 /BaseFont /AmiriQuran '
    '/CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) '
    '/Supplement 0 >> /FontDescriptor $descriptorId 0 R '
    '/DW 1000 /W [$widths] /CIDToGIDMap /Identity >>',
  );
  int scaled(int value) => value * 1000 ~/ font.unitsPerEm;
  addObject(
    descriptorId,
    '<< /Type /FontDescriptor /FontName /AmiriQuran /Flags 4 '
    '/FontBBox [${font.bbox.map(scaled).join(' ')}] '
    '/Ascent ${scaled(font.ascent)} /Descent ${scaled(font.descent)} '
    '/CapHeight ${scaled(font.capHeight)} /ItalicAngle 0 /StemV 80 '
    '/FontFile2 $fontFileId 0 R >>',
  );
  addStreamObject(
    fontFileId,
    '/Length1 ${font.bytes.length} /Filter /FlateDecode',
    _flate(font.bytes),
  );

  final cmapBuffer = StringBuffer()
    ..write('/CIDInit /ProcSet findresource begin\n')
    ..write('12 dict begin\nbegincmap\n')
    ..write(
      '/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) '
      '/Supplement 0 >> def\n',
    )
    ..write('/CMapName /Adobe-Identity-UCS def\n/CMapType 2 def\n')
    ..write('1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n');
  // bfchar على دفعات لا تتجاوز 100 مدخل كما تشترط المواصفة.
  for (var start = 0; start < sortedGids.length; start += 100) {
    final chunk = sortedGids.sublist(
      start,
      math.min(start + 100, sortedGids.length),
    );
    cmapBuffer.write('${chunk.length} beginbfchar\n');
    for (final gid in chunk) {
      final cp = usedGlyphs[gid]!;
      final utf16 = String.fromCharCode(cp).codeUnits
          .map((u) => u.toRadixString(16).padLeft(4, '0').toUpperCase())
          .join();
      cmapBuffer.write(
        '<${gid.toRadixString(16).padLeft(4, '0').toUpperCase()}> <$utf16>\n',
      );
    }
    cmapBuffer.write('endbfchar\n');
  }
  cmapBuffer.write(
    'endcmap\nCMapName currentdict /CMap defineresource '
    'pop\nend\nend',
  );
  addStreamObject(
    toUnicodeId,
    '/Filter /FlateDecode',
    _flate(cmapBuffer.toString().codeUnits),
  );

  for (var i = 0; i < pages.length; i++) {
    final pageId = pageIds[i];
    final contentId = pageId + 1;
    addObject(
      pageId,
      '<< /Type /Page /Parent $pagesId 0 R '
      '/MediaBox [0 0 ${_num(_pageWidth)} ${_num(_pageHeight)}] '
      '/Resources << /Font << /F1 $fontId 0 R >> >> '
      '/Contents $contentId 0 R >>',
    );
    final content = StringBuffer();
    for (final rect in pages[i].rects) {
      content.write(
        '${_colorOp(rect.color)} ${_num(rect.x)} ${_num(rect.y)} '
        '${_num(rect.width)} ${_num(rect.height)} re f\n',
      );
    }
    for (final text in pages[i].texts) {
      content.write(_textLineOp(font, text));
    }
    addStreamObject(
      contentId,
      '/Filter /FlateDecode',
      _flate(content.toString().codeUnits),
    );
  }

  final now = generatedAt ?? today;
  String two(int v) => v.toString().padLeft(2, '0');
  final creationDate =
      'D:${now.year}${two(now.month)}${two(now.day)}'
      '${two(now.hour)}${two(now.minute)}${two(now.second)}';
  // بلا اسم طفل أو فرد عائلة في بيانات الملف الوصفية.
  addObject(
    infoId,
    '<< /Title ${_utf16BeHex('تقرير تقدم الحفظ والمراجعة — إصغاء')} '
    '/Author ${_utf16BeHex('إصغاء')} '
    '/Creator ${_utf16BeHex('إصغاء')} '
    '/CreationDate ($creationDate) /ModDate ($creationDate) >>',
  );

  final out = BytesBuilder()
    ..add('%PDF-1.7\n%'.codeUnits)
    ..add(const [0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);
  final offsets = List<int>.filled(objectCount + 1, 0);
  for (var id = 1; id <= objectCount; id++) {
    offsets[id] = out.length;
    out
      ..add('$id 0 obj\n'.codeUnits)
      ..add(objects[id]!)
      ..add('\nendobj\n'.codeUnits);
  }
  final xrefOffset = out.length;
  final xref = StringBuffer()
    ..write('xref\n0 ${objectCount + 1}\n')
    ..write('0000000000 65535 f \n');
  for (var id = 1; id <= objectCount; id++) {
    xref.write('${offsets[id].toString().padLeft(10, '0')} 00000 n \n');
  }
  xref
    ..write(
      'trailer\n<< /Size ${objectCount + 1} /Root $catalogId 0 R '
      '/Info $infoId 0 R >>\n',
    )
    ..write('startxref\n$xrefOffset\n%%EOF\n');
  out.add(xref.toString().codeUnits);
  return out.toBytes();
}
