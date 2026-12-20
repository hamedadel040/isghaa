// Local family layer for Isghaa — guardian + children, on-device only.
//
// Design notes (honest scope):
// - No account, no server. State is local JSON behind [FamilyStore],
//   following the same pattern as LocalStore (local_store.dart) and
//   KidsStore (kids.dart), so it can later fold into LocalState /
//   optional account sync without touching the UI.
// - Export is password-protected with standard AEAD via the
//   `cryptography` package (Apache-2.0, pure Dart): Argon2id key
//   derivation + ChaCha20-Poly1305, format v2 — see the export/import
//   section below for the envelope, AAD binding, and parameter
//   bounds. The old hand-rolled SHA-256/XOR/HMAC construction (v1)
//   survives only as an import-only migration path for files exported
//   before v2; new exports are always v2. The app itself has had no
//   external security audit, and the UI says so plainly.
// - A wrong password and a tampered/corrupt file are indistinguishable
//   by design (both fail the MAC) and are reported as one error.

import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'safe_prefs.dart';

import 'kids.dart' show isBidiControlOrInvisibleRune, sha256Hex;
import 'i18n.dart';

enum FamilyRole { guardian, child }

extension FamilyRoleLabel on FamilyRole {
  String get arabicLabel => switch (this) {
    FamilyRole.guardian => 'ولي أمر',
    FamilyRole.child => 'ابن/ابنة',
  };

  String labelFor(AppLanguage language) => arabicLabel.tr(language);
}

/// Progress entered/shown per member. All values are validated:
/// memorized ayahs 0..6236 (whole mushaf), wird counts and points >= 0.
class MemberProgress {
  MemberProgress({
    this.memorizedAyahs = 0,
    this.wirdTargetAyahs = 0,
    this.wirdDoneAyahs = 0,
    this.points = 0,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? DateTime.now() {
    validate();
  }

  static const totalAyahs = 6236;
  static const int maxPoints = 10000000;

  /// Ayahs memorized so far (cumulative).
  final int memorizedAyahs;

  /// Daily wird (reading/memorization portion) target, in ayahs.
  final int wirdTargetAyahs;

  /// Ayahs of today's wird completed.
  final int wirdDoneAyahs;

  /// Encouragement points (entered by the guardian).
  final int points;

  final DateTime updatedAt;

  double get memorizedFraction => memorizedAyahs / totalAyahs;

  /// 0..1 of today's wird; 0 when no target is set.
  double get wirdFraction =>
      wirdTargetAyahs <= 0 ? 0 : (wirdDoneAyahs / wirdTargetAyahs).clamp(0, 1);

  void validate() {
    if (memorizedAyahs < 0 || memorizedAyahs > totalAyahs) {
      throw ArgumentError.value(
        memorizedAyahs,
        'memorizedAyahs',
        'must be 0..$totalAyahs',
      );
    }
    // حدود عليا ضد قيم مصنوعة متضخمة في استيراد/نسخة: الورد اليومي
    // لا يتجاوز المصحف كله، والنقاط تشجيعية بسقف واسع.
    if (wirdTargetAyahs < 0 ||
        wirdTargetAyahs > totalAyahs ||
        wirdDoneAyahs < 0 ||
        wirdDoneAyahs > totalAyahs ||
        points < 0 ||
        points > maxPoints) {
      throw ArgumentError('wird counts and points out of range');
    }
  }

  MemberProgress copyWith({
    int? memorizedAyahs,
    int? wirdTargetAyahs,
    int? wirdDoneAyahs,
    int? points,
  }) => MemberProgress(
    memorizedAyahs: memorizedAyahs ?? this.memorizedAyahs,
    wirdTargetAyahs: wirdTargetAyahs ?? this.wirdTargetAyahs,
    wirdDoneAyahs: wirdDoneAyahs ?? this.wirdDoneAyahs,
    points: points ?? this.points,
  );

  Map<String, dynamic> toJson() => {
    'memorizedAyahs': memorizedAyahs,
    'wirdTargetAyahs': wirdTargetAyahs,
    'wirdDoneAyahs': wirdDoneAyahs,
    'points': points,
    'updatedAt': updatedAt.toIso8601String(),
  };

  /// Strict parse for import; returns null on any invalid field.
  static MemberProgress? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final memorized = json['memorizedAyahs'];
    final target = json['wirdTargetAyahs'];
    final done = json['wirdDoneAyahs'];
    final points = json['points'];
    if (memorized is! int || target is! int || done is! int || points is! int) {
      return null;
    }
    try {
      return MemberProgress(
        memorizedAyahs: memorized,
        wirdTargetAyahs: target,
        wirdDoneAyahs: done,
        points: points,
        updatedAt: DateTime.tryParse('${json['updatedAt']}'),
      );
    } on ArgumentError {
      return null;
    }
  }
}

/// اسم عضو كما يُخزَّن ويُعرض: محارف التحكم والاتجاه (U+202A–202E
/// وU+2066–2069 والعلامات وBOM) والمحارف الخفية (U+200B وU+2060
/// ومحدّدات التنويع والوسوم وفراغ برايل...، مطابقة لمجموعة
/// family_sync ومigration 13) تُسقط، وبقية محارف التحكم/الأسطر
/// تنهار لمسافة واحدة. على نمط لقب الأطفال واسم عائلة الخادم:
/// اسم مستورد من ملف عائلة أو ملصوق لا يعيد ترتيب الواجهة حوله
/// ولا ينتحل نصًّا ولا يكون فارغًا بصريًا. U+200C/U+200D يبقيان
/// (إملاء مشروع). يُطبق في المنشئ والمُسند فلا مسار يتجاوزه.
String cleanFamilyMemberName(String raw) => String.fromCharCodes(
  raw.runes.map((r) => isBidiControlOrInvisibleRune(r) ? 0x20 : r),
).replaceAll(RegExp(r'\s+'), ' ').trim();

class FamilyMember {
  FamilyMember({
    required this.id,
    required String name,
    required this.role,
    int? age,
    MemberProgress? progress,
    DateTime? createdAt,
  }) : _name = cleanFamilyMemberName(name),
       progress = progress ?? MemberProgress(),
       createdAt = createdAt ?? DateTime.now() {
    _age = age;
    validate();
  }

  final String id;
  String _name;
  String get name => _name;
  set name(String value) {
    // التعيين المباشر لا يتجاوز التحقق: اسم فارغ/طويل كان
    // يُحفظ ثم يسقط العضو صامتًا عند إعادة التحميل.
    final cleaned = cleanFamilyMemberName(value);
    if (cleaned.isEmpty || cleaned.runes.length > 40) {
      throw ArgumentError.value(value, 'name', 'must be 1..40 characters');
    }
    _name = cleaned;
  }

  FamilyRole role;

  /// Optional age in years, 1..120. Direct assignment is
  /// validated like [name]: an out-of-range age stored through
  /// the field was silently dropped (with the whole member) by
  /// decode on reload — a false save.
  int? _age;
  int? get age => _age;
  set age(int? value) {
    if (value != null && (value < 1 || value > 120)) {
      throw ArgumentError.value(value, 'age', 'must be 1..120');
    }
    _age = value;
  }

  MemberProgress progress;
  final DateTime createdAt;

  void validate() {
    final trimmed = name.trim();
    // بالرونات لا بوحدات UTF-16، كحدّ char_length في عائلة
    // الخادم: اسم إيموجي ضمن ٤٠ حرفًا مقبول هنا وهناك معًا.
    if (trimmed.isEmpty || trimmed.runes.length > 40) {
      throw ArgumentError.value(name, 'name', 'must be 1..40 characters');
    }
    if (age != null && (age! < 1 || age! > 120)) {
      throw ArgumentError.value(age, 'age', 'must be 1..120');
    }
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'role': role.name,
    'age': age,
    'progress': progress.toJson(),
    'createdAt': createdAt.toIso8601String(),
  };

  /// Strict parse for import; returns null on any invalid field.
  static FamilyMember? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final id = json['id'];
    final name = json['name'];
    final role = FamilyRole.values.asNameMap()[json['role']];
    final age = json['age'];
    final progress = MemberProgress.fromJson(json['progress']);
    if (id is! String ||
        id.isEmpty ||
        id.length > 128 ||
        name is! String ||
        role == null) {
      return null;
    }
    if (age != null && age is! int) return null;
    if (progress == null) return null;
    try {
      return FamilyMember(
        id: id,
        name: name.trim(),
        role: role,
        age: age as int?,
        progress: progress,
        createdAt: DateTime.tryParse('${json['createdAt']}'),
      );
    } on ArgumentError {
      return null;
    }
  }
}

String _newId(Random random) {
  final bytes = [for (var i = 0; i < 12; i++) random.nextInt(256)];
  return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// Whole family state + CRUD + guardian-dashboard aggregates.
class FamilyState {
  FamilyState({List<FamilyMember>? members}) : members = members ?? [];

  final List<FamilyMember> members;

  List<FamilyMember> get guardians =>
      members.where((m) => m.role == FamilyRole.guardian).toList();
  List<FamilyMember> get children =>
      members.where((m) => m.role == FamilyRole.child).toList();

  FamilyMember? byId(String id) {
    for (final m in members) {
      if (m.id == id) return m;
    }
    return null;
  }

  /// A guardian whose age is stated must be an adult. Enforced on
  /// add/edit (the guardian's own acts), not in [FamilyMember] or
  /// import parsing, so a legacy/imported record with a younger
  /// "guardian" still loads instead of failing the whole import —
  /// it just cannot be re-saved until the age or role is fixed.
  /// A child's age has no upper bound here: an adult son/daughter
  /// whose progress the family follows is legitimate.
  static void _validateRoleAge(FamilyRole role, int? age) {
    if (role == FamilyRole.guardian && age != null && age < 18) {
      throw ArgumentError.value(age, 'age', 'guardian must be an adult');
    }
  }

  FamilyMember addMember({
    required String name,
    required FamilyRole role,
    int? age,
    Random? random,
  }) {
    _validateRoleAge(role, age);
    if (members.length >= maxMembers) {
      throw ArgumentError('family member limit reached');
    }
    final member = FamilyMember(
      id: _newId(random ?? Random.secure()),
      name: name.trim(),
      role: role,
      age: age,
    );
    members.add(member);
    return member;
  }

  /// Edits name/role/age of [id]. Returns false when not found.
  bool updateMember(
    String id, {
    String? name,
    FamilyRole? role,
    int? age,
    bool clearAge = false,
  }) {
    final member = byId(id);
    if (member == null) return false;
    _validateRoleAge(
      role ?? member.role,
      clearAge ? null : (age ?? member.age),
    );
    // Validate on a copy first so a bad edit never corrupts the member.
    final probe = FamilyMember(
      id: member.id,
      name: (name ?? member.name).trim(),
      role: role ?? member.role,
      age: clearAge ? null : (age ?? member.age),
      progress: member.progress,
      createdAt: member.createdAt,
    );
    member
      ..name = probe.name
      ..role = probe.role
      ..age = probe.age;
    return true;
  }

  bool removeMember(String id) {
    final before = members.length;
    members.removeWhere((m) => m.id == id);
    return members.length != before;
  }

  /// Replaces progress of [id] (validated by [MemberProgress]).
  bool updateProgress(String id, MemberProgress progress) {
    final member = byId(id);
    if (member == null) return false;
    member.progress = progress;
    return true;
  }

  /// Merges [other] into this state by member id (imported wins).
  /// Returns how many members were added vs updated.
  ({int added, int updated}) mergeFrom(FamilyState other) {
    // ذرّي ضد السقف: دمج يتجاوزه كان يُحفظ ثم يسقط الفائض
    // صامتًا عند إعادة التحميل (decode يقصّ عند maxMembers).
    final newIds = other.members
        .map((m) => m.id)
        .where((id) => byId(id) == null)
        .toSet();
    if (members.length + newIds.length > maxMembers) {
      throw ArgumentError('family member limit reached');
    }
    var added = 0;
    var updated = 0;
    for (final incoming in other.members) {
      final index = members.indexWhere((m) => m.id == incoming.id);
      if (index >= 0) {
        members[index] = incoming;
        updated++;
      } else {
        members.add(incoming);
        added++;
      }
    }
    return (added: added, updated: updated);
  }

  // --- Guardian dashboard aggregates (children only) ---

  int get childrenCount => children.length;
  int get totalMemorizedAyahs =>
      children.fold(0, (sum, m) => sum + m.progress.memorizedAyahs);
  int get totalPoints => children.fold(0, (sum, m) => sum + m.progress.points);
  int get totalWirdDoneAyahs =>
      children.fold(0, (sum, m) => sum + m.progress.wirdDoneAyahs);
  int get totalWirdTargetAyahs =>
      children.fold(0, (sum, m) => sum + m.progress.wirdTargetAyahs);

  /// Mean wird completion across children who have a target; 0 if none.
  double get averageWirdFraction {
    final withTarget = children
        .where((m) => m.progress.wirdTargetAyahs > 0)
        .toList();
    if (withTarget.isEmpty) return 0;
    return withTarget.fold(0.0, (s, m) => s + m.progress.wirdFraction) /
        withTarget.length;
  }

  /// Children sorted by memorized ayahs, most first (dashboard order).
  List<FamilyMember> get childrenByProgress => children
    ..sort(
      (a, b) => b.progress.memorizedAyahs.compareTo(a.progress.memorizedAyahs),
    );

  Map<String, dynamic> toJson() => {
    'v': 1,
    'members': [for (final m in members) m.toJson()],
  };

  String encode() => jsonEncode(toJson());

  /// سقف أعضاء العائلة المحلية/المستوردة ضد قائمة مصنوعة متضخمة.
  static const int maxMembers = 200;

  /// Tolerant decode for local storage: corrupt local data never
  /// blocks the app, and one corrupt member does not silently lose
  /// the rest of the family (salvage per member, capped). A missing
  /// `v` is read as the original v1 shape (migration). Import uses
  /// [decodeStrict] instead, which rejects any defect wholesale.
  static FamilyState decode(String? raw) {
    if (raw == null || raw.isEmpty) return FamilyState();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return FamilyState();
      final version = decoded['v'];
      if (version != null && version != 1) return FamilyState();
      final rawMembers = decoded['members'];
      if (rawMembers is! List) return FamilyState();
      final members = <FamilyMember>[];
      final seenIds = <String>{};
      var scanned = 0;
      for (final entry in rawMembers) {
        if (++scanned > maxMembers * 4 || members.length >= maxMembers) {
          break;
        }
        final member = FamilyMember.fromJson(entry);
        if (member != null && seenIds.add(member.id)) members.add(member);
      }
      return FamilyState(members: members);
    } catch (_) {
      return FamilyState();
    }
  }

  /// Strict decode: any structural problem throws [FamilyImportException].
  static FamilyState decodeStrict(String raw) {
    final Object? json;
    try {
      json = jsonDecode(raw);
    } on FormatException {
      throw const FamilyImportException(FamilyImportError.malformed);
    }
    return fromJsonStrict(json);
  }

  static FamilyState fromJsonStrict(Object? json) {
    if (json is! Map<String, dynamic> || json['v'] != 1) {
      throw const FamilyImportException(FamilyImportError.malformed);
    }
    final rawMembers = json['members'];
    if (rawMembers is! List || rawMembers.length > maxMembers) {
      throw const FamilyImportException(FamilyImportError.malformed);
    }
    final members = <FamilyMember>[];
    final seenIds = <String>{};
    for (final raw in rawMembers) {
      final member = FamilyMember.fromJson(raw);
      if (member == null || !seenIds.add(member.id)) {
        throw const FamilyImportException(FamilyImportError.malformed);
      }
      members.add(member);
    }
    return FamilyState(members: members);
  }
}

/// هل يستلزم استيراد [imported] فوق [current] موافقة ولي أمر
/// صريحة؟ إضافة ابن/ابنة يدويًا مشروطة بتلك الموافقة، والاستيراد
/// (دمجًا أو استبدالًا) لا يجوز أن يكون بابًا خلفيًا يضيف أبناء
/// جددًا بلا تأكيد. ابن قائم أصلًا على الجهاز بنفس المعرف والدور
/// سبقت موافقته، فتحديث تقدمه من ملف لا يعيد السؤال — كتعديل
/// ابن قائم يدويًا تمامًا. ملف بلا أبناء جدد لا يستلزم شيئًا.
bool familyImportNeedsGuardianConsent({
  required FamilyState current,
  required FamilyState imported,
}) => imported.children.any(
  (child) => current.byId(child.id)?.role != FamilyRole.child,
);

abstract interface class FamilyStore {
  Future<FamilyState> load();
  Future<void> save(FamilyState state);
}

/// SharedPreferences-backed store: local JSON, offline, no account.
/// Integration point: when folding into LocalStore, move this key's
/// payload under LocalState and keep this class as a thin adapter.
class SharedPrefsFamilyStore implements FamilyStore {
  static const _key = 'isghaa.family.v1';

  @override
  Future<FamilyState> load() async {
    final prefs = await SharedPreferences.getInstance();
    return FamilyState.decode(safePrefsString(prefs, _key));
  }

  @override
  Future<void> save(FamilyState state) async {
    final prefs = await SharedPreferences.getInstance();
    // false من المنصة = لم يصل القرص: الرمي يجعل الواجهة تعلن
    // تعذّر الحفظ بدل نجاح كاذب يختفي عند إعادة الفتح.
    if (!await prefs.setString(_key, state.encode())) {
      throw StateError('family state save failed');
    }
  }
}

/// In-memory store for tests and previews.
class MemoryFamilyStore implements FamilyStore {
  MemoryFamilyStore([FamilyState? initial]) : _state = initial ?? FamilyState();

  FamilyState _state;
  int saveCount = 0;

  @override
  Future<FamilyState> load() async => FamilyState.decode(_state.encode());

  @override
  Future<void> save(FamilyState state) async {
    saveCount++;
    _state = FamilyState.decode(state.encode());
  }
}

// --- Password-protected export / import ---
//
// Format v2 (current, the only format [exportFamily] writes):
//   key  = Argon2id(password, salt, m/t/p from the envelope, 32 bytes)
//   box  = ChaCha20-Poly1305 AEAD (IETF, 12-byte nonce, 16-byte tag)
//   AAD  = canonical header string binding format, version, kdf,
//          cipher, Argon2 parameters, salt and nonce, so tampering
//          with any header field fails authentication.
// Format v1 (legacy, import only): the old hand-rolled SHA-256/XOR/
// HMAC construction. It is kept solely so files exported before v2
// still import; re-exporting upgrades them. Never write v1 again.
//
// A wrong password and a tampered/corrupt file are indistinguishable
// by design (both fail AEAD/MAC verification) and are reported as one
// Arabic error that leaks nothing about which happened or about the
// contents. Structural problems (not our format, bad base64, crafted
// KDF parameters outside safe bounds) are rejected before any key
// derivation, so a hostile file cannot DoS the import.

enum FamilyImportError {
  /// Wrong password OR tampered/corrupt payload (indistinguishable).
  wrongPasswordOrCorrupt,
  malformed,
  unsupportedVersion,
  weakPassword,
}

class FamilyImportException implements Exception {
  const FamilyImportException(this.error);

  final FamilyImportError error;

  String get arabicMessage => switch (error) {
    FamilyImportError.wrongPasswordOrCorrupt =>
      'كلمة المرور غير صحيحة أو الملف تالف/معدَّل. لم يتم استيراد شيء.',
    FamilyImportError.malformed =>
      'هذا النص ليس ملف عائلة صالحًا من «إصغاء». لم يتم استيراد شيء.',
    FamilyImportError.unsupportedVersion =>
      'إصدار ملف التصدير أو طريقة تشفيره غير مدعومة في هذه النسخة من التطبيق.',
    FamilyImportError.weakPassword => 'كلمة المرور قصيرة: ٨ أحرف على الأقل.',
  };

  String messageFor(AppLanguage language) => arabicMessage.tr(language);

  @override
  String toString() => 'FamilyImportException($error)';
}

const familyExportFormat = 'isghaa-family';

/// Version written by [exportFamily]. Import also accepts v1 (legacy).
const familyExportVersion = 2;
const familyMinPasswordLength = 8;

/// Argon2id parameters for new exports: OWASP's first recommendation
/// (19 MiB, 2 iterations, parallelism 1). Measured ~0.2s for the pure
/// Dart implementation on a desktop VM; expect well under a second on
/// a phone, paid once per export/import. Stored in the envelope (and
/// bound into the AAD) so they can rise in future exports.
const familyArgon2MemoryKiB = 19 * 1024;
const familyArgon2Iterations = 2;
const familyArgon2Parallelism = 1;

// Safe bounds for parameters read from an untrusted envelope. The
// product cap bounds total KDF work (~128 MiB-passes) regardless of
// how memory/iterations are combined; the floors refuse absurdly
// weak parameters no real export of this app would produce.
const _minArgon2MemoryKiB = 8 * 1024;
const _maxArgon2MemoryKiB = 64 * 1024;
const _maxArgon2Iterations = 10;
const _maxArgon2Parallelism = 4;
const _maxArgon2WorkKiBPasses = 128 * 1024;
const _maxExportBytes = 2 * 1024 * 1024;
const _saltLength = 16;
const _nonceLength = 12; // ChaCha20-Poly1305 IETF nonce
const _macLength = 16; // Poly1305 tag

const _kdfName = 'argon2id';
const _cipherName = 'chacha20-poly1305';

/// Canonical AAD binding every header field that influences decryption.
List<int> _aad({
  required int memoryKiB,
  required int iterations,
  required int parallelism,
  required List<int> salt,
  required List<int> nonce,
}) => utf8.encode(
  '$familyExportFormat|$familyExportVersion|$_kdfName'
  '|m=$memoryKiB,t=$iterations,p=$parallelism|$_cipherName'
  '|salt=${base64Encode(salt)}|nonce=${base64Encode(nonce)}',
);

Future<SecretKey> _deriveArgon2Key(
  String password,
  List<int> salt, {
  required int memoryKiB,
  required int iterations,
  required int parallelism,
}) async {
  final passwordKey = SecretKey(utf8.encode(password));
  try {
    return await Argon2id(
      parallelism: parallelism,
      memory: memoryKiB,
      iterations: iterations,
      hashLength: 32,
    ).deriveKey(secretKey: passwordKey, nonce: salt);
  } finally {
    passwordKey.destroy();
  }
}

/// Exports [state] as a password-protected JSON envelope string
/// (format v2: Argon2id + ChaCha20-Poly1305), suitable to save as a
/// file or copy/share as text.
/// Throws [FamilyImportException] with weakPassword if too short.
Future<String> exportFamily(
  FamilyState state,
  String password, {
  Random? random,
}) async {
  if (password.length < familyMinPasswordLength) {
    throw const FamilyImportException(FamilyImportError.weakPassword);
  }
  final rng = random ?? Random.secure();
  final salt = [for (var i = 0; i < _saltLength; i++) rng.nextInt(256)];
  final nonce = [for (var i = 0; i < _nonceLength; i++) rng.nextInt(256)];

  final plaintext = utf8.encode(
    jsonEncode({
      'exportedAt': DateTime.now().toIso8601String(),
      'family': state.toJson(),
    }),
  );
  final key = await _deriveArgon2Key(
    password,
    salt,
    memoryKiB: familyArgon2MemoryKiB,
    iterations: familyArgon2Iterations,
    parallelism: familyArgon2Parallelism,
  );
  try {
    final box = await Chacha20.poly1305Aead().encrypt(
      plaintext,
      secretKey: key,
      nonce: nonce,
      aad: _aad(
        memoryKiB: familyArgon2MemoryKiB,
        iterations: familyArgon2Iterations,
        parallelism: familyArgon2Parallelism,
        salt: salt,
        nonce: nonce,
      ),
    );
    return jsonEncode({
      'format': familyExportFormat,
      'v': familyExportVersion,
      'kdf': _kdfName,
      'cipher': _cipherName,
      'argon2': {
        'memoryKiB': familyArgon2MemoryKiB,
        'iterations': familyArgon2Iterations,
        'parallelism': familyArgon2Parallelism,
      },
      'salt': base64Encode(salt),
      'nonce': base64Encode(nonce),
      'mac': base64Encode(box.mac.bytes),
      'data': base64Encode(box.cipherText),
    });
  } finally {
    key.destroy();
  }
}

List<int> _decodeBase64Field(Map<String, dynamic> json, String field) {
  final value = json[field];
  if (value is! String) {
    throw const FamilyImportException(FamilyImportError.malformed);
  }
  try {
    return base64Decode(value);
  } on FormatException {
    throw const FamilyImportException(FamilyImportError.malformed);
  }
}

FamilyState _decodePayload(List<int> plaintext) {
  final Object? payload;
  try {
    payload = jsonDecode(utf8.decode(plaintext));
  } on FormatException {
    // Authentication passed, so this means a producer bug, not the user.
    throw const FamilyImportException(FamilyImportError.malformed);
  }
  if (payload is! Map<String, dynamic>) {
    throw const FamilyImportException(FamilyImportError.malformed);
  }
  return FamilyState.fromJsonStrict(payload['family']);
}

Future<FamilyState> _importFamilyV2(
  Map<String, dynamic> json,
  String password,
) async {
  if (json['kdf'] != _kdfName || json['cipher'] != _cipherName) {
    throw const FamilyImportException(FamilyImportError.unsupportedVersion);
  }
  final params = json['argon2'];
  if (params is! Map<String, dynamic>) {
    throw const FamilyImportException(FamilyImportError.malformed);
  }
  final memoryKiB = params['memoryKiB'];
  final iterations = params['iterations'];
  final parallelism = params['parallelism'];
  if (memoryKiB is! int ||
      iterations is! int ||
      parallelism is! int ||
      memoryKiB < _minArgon2MemoryKiB ||
      memoryKiB > _maxArgon2MemoryKiB ||
      iterations < 1 ||
      iterations > _maxArgon2Iterations ||
      parallelism < 1 ||
      parallelism > _maxArgon2Parallelism ||
      memoryKiB * iterations > _maxArgon2WorkKiBPasses) {
    throw const FamilyImportException(FamilyImportError.malformed);
  }
  final salt = _decodeBase64Field(json, 'salt');
  final nonce = _decodeBase64Field(json, 'nonce');
  final mac = _decodeBase64Field(json, 'mac');
  final ciphertext = _decodeBase64Field(json, 'data');
  if (salt.length != _saltLength ||
      nonce.length != _nonceLength ||
      mac.length != _macLength ||
      ciphertext.isEmpty) {
    throw const FamilyImportException(FamilyImportError.malformed);
  }

  final key = await _deriveArgon2Key(
    password,
    salt,
    memoryKiB: memoryKiB,
    iterations: iterations,
    parallelism: parallelism,
  );
  try {
    final plaintext = await Chacha20.poly1305Aead().decrypt(
      SecretBox(ciphertext, nonce: nonce, mac: Mac(mac)),
      secretKey: key,
      aad: _aad(
        memoryKiB: memoryKiB,
        iterations: iterations,
        parallelism: parallelism,
        salt: salt,
        nonce: nonce,
      ),
    );
    return _decodePayload(plaintext);
  } on SecretBoxAuthenticationError {
    // Wrong password or any tampering: one indistinguishable error.
    throw const FamilyImportException(FamilyImportError.wrongPasswordOrCorrupt);
  } finally {
    key.destroy();
  }
}

/// Imports a password-protected export produced by [exportFamily]
/// (v2), or a legacy v1 export from before the AEAD migration.
/// Authentication is verified before any plaintext is returned; a
/// wrong password or any tampering throws wrongPasswordOrCorrupt and
/// nothing is imported. Structural problems throw
/// malformed/unsupportedVersion.
Future<FamilyState> importFamily(String envelope, String password) async {
  if (envelope.length > _maxExportBytes) {
    throw const FamilyImportException(FamilyImportError.malformed);
  }
  if (password.isEmpty) {
    throw const FamilyImportException(FamilyImportError.wrongPasswordOrCorrupt);
  }
  final Object? json;
  try {
    json = jsonDecode(envelope.trim());
  } on FormatException {
    throw const FamilyImportException(FamilyImportError.malformed);
  }
  if (json is! Map<String, dynamic> || json['format'] != familyExportFormat) {
    throw const FamilyImportException(FamilyImportError.malformed);
  }
  return switch (json['v']) {
    2 => _importFamilyV2(json, password),
    1 => _importFamilyV1Legacy(json, password),
    _ => throw const FamilyImportException(
      FamilyImportError.unsupportedVersion,
    ),
  };
}

// --- Legacy v1 import (read-only migration path) ---
//
// The pre-v2 hand-rolled construction, kept ONLY to import old files:
// iterated salted SHA-256 KDF, XOR keystream block i =
// SHA-256(encKey|nonce|i), encrypt-then-HMAC-SHA-256 verified in
// constant time before decryption. Do not reuse for anything new;
// [exportFamily] always writes v2, so importing then re-exporting
// upgrades a legacy file to Argon2id + ChaCha20-Poly1305.

const _legacyVersion = 1;
const _maxLegacyKdfIterations = 2000000; // refuse crafted DoS files

List<int> _sha256Bytes(List<int> input) {
  final hex = sha256Hex(input);
  return [
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ];
}

List<int> _legacyDeriveKey(String password, List<int> salt, int iterations) {
  var key = _sha256Bytes([...salt, ...utf8.encode(password)]);
  for (var i = 1; i < iterations; i++) {
    key = _sha256Bytes([...salt, ...key]);
  }
  return key;
}

/// Standard HMAC-SHA-256 (RFC 2104) over the local SHA-256.
List<int> _hmacSha256(List<int> key, List<int> message) {
  const blockSize = 64;
  var k = key.length > blockSize ? _sha256Bytes(key) : key;
  k = [...k, ...List.filled(blockSize - k.length, 0)];
  final inner = _sha256Bytes([for (final b in k) b ^ 0x36, ...message]);
  return _sha256Bytes([for (final b in k) b ^ 0x5c, ...inner]);
}

bool _constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

List<int> _legacyXorKeystream(
  List<int> encKey,
  List<int> nonce,
  List<int> data,
) {
  final out = List<int>.filled(data.length, 0);
  var offset = 0;
  var counter = 0;
  while (offset < data.length) {
    final block = _sha256Bytes([
      ...encKey,
      ...nonce,
      (counter >> 24) & 0xff,
      (counter >> 16) & 0xff,
      (counter >> 8) & 0xff,
      counter & 0xff,
    ]);
    final take = min(block.length, data.length - offset);
    for (var i = 0; i < take; i++) {
      out[offset + i] = data[offset + i] ^ block[i];
    }
    offset += take;
    counter++;
  }
  return out;
}

FamilyState _importFamilyV1Legacy(Map<String, dynamic> json, String password) {
  final iterations = json['iterations'];
  if (json['kdf'] != 'sha256-iter' ||
      iterations is! int ||
      iterations < 1000 ||
      iterations > _maxLegacyKdfIterations) {
    throw const FamilyImportException(FamilyImportError.malformed);
  }
  final salt = _decodeBase64Field(json, 'salt');
  final nonce = _decodeBase64Field(json, 'nonce');
  final mac = _decodeBase64Field(json, 'mac');
  final ciphertext = _decodeBase64Field(json, 'data');
  if (salt.length != 16 || nonce.length != 16 || mac.length != 32) {
    throw const FamilyImportException(FamilyImportError.malformed);
  }

  final derived = _legacyDeriveKey(password, salt, iterations);
  final macKey = _sha256Bytes([...derived, ...utf8.encode('isghaa-mac')]);
  final expectedMac = _hmacSha256(macKey, [
    ...utf8.encode('$familyExportFormat:$_legacyVersion:'),
    ...salt,
    ...nonce,
    ...ciphertext,
  ]);
  if (!_constantTimeEquals(expectedMac, mac)) {
    throw const FamilyImportException(FamilyImportError.wrongPasswordOrCorrupt);
  }

  final encKey = _sha256Bytes([...derived, ...utf8.encode('isghaa-enc')]);
  return _decodePayload(_legacyXorKeystream(encKey, nonce, ciphertext));
}
