import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import 'safe_prefs.dart';

// Local-first user state for Isghaa: no account needed. Everything lives
// on the device behind this small interface so it can later be swapped
// for a database and optional account sync without touching the UI.

class AyahPosition {
  const AyahPosition({required this.surah, required this.ayah});

  final int surah; // 1-114
  final int ayah; // 1-based inside the surah

  String get key => '$surah:$ayah';

  /// عدد آيات كل سورة (مطابق لبيانات Tanzil المضمّنة، مجموعه
  /// 6236؛ يحرسه اختبار ضد فهرس المصحف). يرفض مواضع مستحيلة من
  /// بيانات تالفة/مصنوعة دون تحميل فهرس المصحف عند الإقلاع.
  static const List<int> ayahCounts = [
    7,
    286,
    200,
    176,
    120,
    165,
    206,
    75,
    129,
    109,
    123,
    111,
    43,
    52,
    99,
    128,
    111,
    110,
    98,
    135,
    112,
    78,
    118,
    64,
    77,
    227,
    93,
    88,
    69,
    60,
    34,
    30,
    73,
    54,
    45,
    83,
    182,
    88,
    75,
    85,
    54,
    53,
    89,
    59,
    37,
    35,
    38,
    29,
    18,
    45,
    60,
    49,
    62,
    55,
    78,
    96,
    29,
    22,
    24,
    13,
    14,
    11,
    11,
    18,
    12,
    12,
    30,
    52,
    52,
    44,
    28,
    28,
    20,
    56,
    40,
    31,
    50,
    40,
    46,
    42,
    29,
    19,
    36,
    25,
    22,
    17,
    19,
    26,
    30,
    20,
    15,
    21,
    11,
    8,
    8,
    19,
    5,
    8,
    8,
    11,
    11,
    8,
    3,
    9,
    5,
    4,
    7,
    3,
    6,
    3,
    5,
    4,
    5,
    6,
  ];

  static bool isValid(int surah, int ayah) =>
      surah >= 1 && surah <= 114 && ayah >= 1 && ayah <= ayahCounts[surah - 1];

  static AyahPosition? fromKey(String key) {
    if (key.length > 8) return null;
    final parts = key.split(':');
    if (parts.length != 2) return null;
    // أرقام غربية فقط: int.tryParse وحده يقبل «+2» و« 2» و«0x2»
    // فتمر مفاتيح تالفة/مصنوعة كأنها قانونية.
    bool digitsOnly(String part) =>
        part.isNotEmpty && part.codeUnits.every((u) => u >= 0x30 && u <= 0x39);
    if (!digitsOnly(parts[0]) || !digitsOnly(parts[1])) return null;
    final surah = int.parse(parts[0]);
    final ayah = int.parse(parts[1]);
    if (!isValid(surah, ayah)) {
      return null;
    }
    return AyahPosition(surah: surah, ayah: ayah);
  }

  bool get isValidPosition => isValid(surah, ayah);

  Map<String, dynamic> toJson() => {'surah': surah, 'ayah': ayah};

  static AyahPosition? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final surah = json['surah'];
    final ayah = json['ayah'];
    if (surah is! int || ayah is! int) return null;
    if (!isValid(surah, ayah)) {
      return null;
    }
    return AyahPosition(surah: surah, ayah: ayah);
  }

  @override
  bool operator ==(Object other) =>
      other is AyahPosition && other.surah == surah && other.ayah == ayah;

  @override
  int get hashCode => Object.hash(surah, ayah);

  @override
  String toString() => 'AyahPosition($key)';
}

class LocalState {
  /// مواضع مستحيلة (من بيانات تالفة أو مستدعٍ مخطئ) تُسقط عند
  /// الإنشاء فلا تصل واجهة تفتح سورة/آية غير موجودة فتنهار،
  /// ولا تتضخم نسبة الحفظ فوق 1.
  LocalState({
    AyahPosition? lastPosition,
    Set<AyahPosition>? bookmarks,
    Set<AyahPosition>? memorized,
  }) : lastPosition = (lastPosition?.isValidPosition ?? false)
           ? lastPosition
           : null,
       bookmarks = {
         for (final p in bookmarks ?? const <AyahPosition>{})
           if (p.isValidPosition) p,
       },
       memorized = {
         for (final p in memorized ?? const <AyahPosition>{})
           if (p.isValidPosition) p,
       };

  AyahPosition? lastPosition;
  final Set<AyahPosition> bookmarks;

  /// Ayahs the user marked as memorized (basic hifz progress).
  final Set<AyahPosition> memorized;

  static const totalAyahs = 6236;

  double get memorizedFraction =>
      totalAyahs == 0 ? 0 : memorized.length / totalAyahs;

  List<AyahPosition> get sortedBookmarks => bookmarks.toList()
    ..sort(
      (a, b) => a.surah != b.surah
          ? a.surah.compareTo(b.surah)
          : a.ayah.compareTo(b.ayah),
    );

  String encode() => jsonEncode({
    'v': 1,
    'lastPosition': lastPosition?.toJson(),
    'bookmarks': [for (final b in sortedBookmarks) b.key],
    'memorized': [for (final m in memorized) m.key],
  });

  static LocalState decode(String? raw) {
    if (raw == null || raw.isEmpty) return LocalState();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return LocalState();
      // إنقاذ جزئي: قائمة واحدة بنوع خاطئ لا تُفقد بقية الحالة
      // السليمة، والفحص محصور العدد ضد قائمة مصنوعة متضخمة.
      Set<AyahPosition> positions(String key) {
        final rawList = decoded[key];
        if (rawList is! List) return <AyahPosition>{};
        final out = <AyahPosition>{};
        var scanned = 0;
        for (final entry in rawList) {
          if (++scanned > totalAyahs * 4 || out.length >= totalAyahs) break;
          if (entry is String) {
            final position = AyahPosition.fromKey(entry);
            if (position != null) out.add(position);
          }
        }
        return out;
      }

      return LocalState(
        lastPosition: AyahPosition.fromJson(decoded['lastPosition']),
        bookmarks: positions('bookmarks'),
        memorized: positions('memorized'),
      );
    } catch (_) {
      // Corrupt local data must never block opening the mushaf.
      return LocalState();
    }
  }
}

abstract interface class LocalStore {
  Future<LocalState> load();
  Future<void> save(LocalState state);
}

/// SharedPreferences-backed store: simple, durable, offline.
class SharedPrefsLocalStore implements LocalStore {
  static const _key = 'isghaa.local_state.v1';

  @override
  Future<LocalState> load() async {
    final prefs = await SharedPreferences.getInstance();
    return LocalState.decode(safePrefsString(prefs, _key));
  }

  @override
  Future<void> save(LocalState state) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, state.encode());
  }
}

/// In-memory store for tests and previews.
class MemoryLocalStore implements LocalStore {
  MemoryLocalStore([LocalState? initial]) : _state = initial ?? LocalState();

  LocalState _state;
  int saveCount = 0;

  @override
  Future<LocalState> load() async => LocalState.decode(_state.encode());

  @override
  Future<void> save(LocalState state) async {
    saveCount++;
    _state = LocalState.decode(state.encode());
  }
}

/// App-wide holder: loads once, mutates, persists on every change.
class LocalStateController {
  LocalStateController(this._store);

  final LocalStore _store;
  LocalState _state = LocalState();
  bool _loaded = false;

  /// تحميل جارٍ يُشارَك بين النداءات المتزامنة: بدونه تحميلان
  /// متوازيان قد يعيد ثانيهما لقطة أقدم فيدهس تبديلًا حدث بينهما.
  Future<LocalState>? _loading;

  /// عمليات التعديل متسلسلة: ضغطتان سريعتان على علامة (أو تبديل
  /// وموضع أخير معًا) لا تتسابق حفظاتهما فينتهي القرص بعكس
  /// الذاكرة، وفشل حفظ يتراجع عن تعديله قبل أن تبدأ العملية
  /// التالية فلا تتباعد الذاكرة عما على الجهاز بصمت.
  Future<void> _queue = Future<void>.value();

  static final LocalStateController instance = LocalStateController(
    SharedPrefsLocalStore(),
  );

  LocalState get state => _state;
  bool get loaded => _loaded;

  /// تصفير متزامن لعزل الاختبارات: الـsingleton يعيش طوال عملية
  /// الاختبار، وسلسلة عملياته المدرجة من منطقة زمن وهمي لاختبار
  /// سابق لا تتقدم في الاختبار التالي فتعلق تبديلاته. لا يُستخدم
  /// في التطبيق: حالة المستخدم لا تُصفَّر إلا بحذف بياناته صراحة.
  @visibleForTesting
  void resetForTesting() {
    _state = LocalState();
    _loaded = false;
    _loading = null;
    _queue = Future<void>.value();
  }

  Future<LocalState> load() {
    if (_loaded) return Future.value(_state);
    final loading = _loading;
    if (loading != null) return loading;
    final future = () async {
      _state = await _store.load();
      _loaded = true;
      return _state;
    }();
    _loading = future;
    future.then(
      (_) => _forgetLoad(future),
      onError: (_) => _forgetLoad(future),
    );
    return future;
  }

  void _forgetLoad(Future<LocalState> future) {
    if (identical(_loading, future)) _loading = null;
  }

  Future<T> _enqueue<T>(Future<T> Function() operation) {
    final result = _queue.then((_) => operation());
    // الطابور يكمل بعد فشل عملية؛ الفشل يصل لصاحبها وحده.
    _queue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<void> _persist() => _store.save(_state);

  /// استبدال الحالة كلها من مصدر خارجي موثوق داخل التطبيق
  /// (دمج مزامنة التقدم الاختيارية) مع تحديث نسخة الذاكرة
  /// والحفظ معًا، حتى لا يدهس أول تبديل تالٍ نتيجة الدمج.
  /// فشل الحفظ يعيد الحالة السابقة ويرمي.
  Future<void> replaceState(LocalState state) => _enqueue(() async {
    await load();
    final previous = _state;
    _state = LocalState.decode(state.encode());
    try {
      await _persist();
    } catch (_) {
      _state = previous;
      rethrow;
    }
  });

  /// موضع مستحيل يُتجاهل: لا يُحفظ ما سيُسقط عند القراءة التالية
  /// ولا يفتح «أكمل القراءة» على آية غير موجودة.
  Future<void> setLastPosition(AyahPosition position) {
    if (!position.isValidPosition) return Future<void>.value();
    return _enqueue(() async {
      await load();
      final previous = _state.lastPosition;
      _state.lastPosition = position;
      try {
        await _persist();
      } catch (_) {
        _state.lastPosition = previous;
        rethrow;
      }
    });
  }

  /// Returns true when the bookmark is now present. An impossible
  /// position is ignored and returns false.
  Future<bool> toggleBookmark(AyahPosition position) {
    if (!position.isValidPosition) return Future<bool>.value(false);
    return _enqueue(() => _toggle(position, bookmark: true));
  }

  Future<bool> _toggle(AyahPosition position, {required bool bookmark}) async {
    await load();
    // الحالة قد تُستبدل بـreplaceState بين الإدراج والتنفيذ؛
    // التبديل على مجموعة الحالة الحالية دائمًا.
    final current = bookmark ? _state.bookmarks : _state.memorized;
    final added = current.add(position);
    if (!added) current.remove(position);
    try {
      await _persist();
    } catch (_) {
      if (added) {
        current.remove(position);
      } else {
        current.add(position);
      }
      rethrow;
    }
    return added;
  }

  bool isBookmarked(AyahPosition position) =>
      _state.bookmarks.contains(position);

  /// Returns true when the ayah is now marked memorized. An
  /// impossible position is ignored and returns false.
  Future<bool> toggleMemorized(AyahPosition position) {
    if (!position.isValidPosition) return Future<bool>.value(false);
    return _enqueue(() => _toggle(position, bookmark: false));
  }

  bool isMemorized(AyahPosition position) =>
      _state.memorized.contains(position);
}
