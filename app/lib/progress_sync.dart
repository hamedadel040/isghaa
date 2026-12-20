// SPDX-License-Identifier: AGPL-3.0-or-later
/// مزامنة تقدم الحساب الاختياري (عميل فقط) — طبقة فوق مخطط
/// Supabase الجاهز في `supabase/` (جداول `ayah_marks` و
/// `reading_state` و`sync_tombstones`، RLS صاحب-فقط).
///
/// قواعد ثابتة لهذه الطبقة:
/// - الضيف/المحلي كامل دائمًا: بلا حساب أو بلا إعداد بناء أو عند
///   أي فشل مزامنة، البيانات المحلية لا تُمسّ ولا يُحجب شيء.
///   المزامنة لا تبدأ إلا بطلب صريح ([ProgressSyncController.syncNow])
///   وجلسة صالحة من طبقة الحساب؛ لا شبكة في الخلفية هنا.
/// - النطاق تقدم صاحب الحساب نفسه فقط: الآيات المعلّمة محفوظة
///   والإشارات المرجعية وآخر موضع قراءة (ما في [LocalState])،
///   ثم مرحلة موسّعة مستقلة الفشل لخطة الحفظ المنقّاة
///   وإحصاءات نشاط يومية مجمّعة آمنة (plan_stats_sync.dart:
///   لا إشارات AI ولا ملحوظات أخطاء ولا صوت). تقدم أعضاء
///   العائلة (`member_progress`) وإعدادات التطبيق والأذكار
///   والورد خارج النطاق ولا تُرفع ضمنيًا أبدًا. فشل المرحلة
///   الموسّعة (جداولها غير مطبقة خادميًا بعد، أو خطة محلية
///   تالفة) لا يفشل الأساسية ولا يُخفى: يُعلن في النتيجة.
/// - لا أسرار ولا صوت: الحمولة أرقام سورة/آية ونوع علامة وموضع
///   وطوابع زمنية ومعرّف صاحب الحساب فقط. كلمة المرور والبريد
///   وتوكن التحديث والتسجيلات لا تدخل أي طلب؛ توكن الوصول في
///   ترويسة Authorization وحدها ولا يُطبع ولا يُحفظ هنا.
/// - لا فقدان تقدم بصمت: الدمج ثلاثي (قاعدة آخر مزامنة ناجحة +
///   محلي + خادم) بقواعد حتمية موثقة في [mergeProgress]. الحذف
///   الصريح ينتشر بشواهد (tombstones) ولا يُبعث المحذوف من جهاز
///   لم يرَ الحذف بعد؛ والإضافات من جهازين تتحد.
/// - الواجهة (progress_sync_page.dart) زر صريح فقط داخل قسم
///   الحساب: لا مزامنة عند الفتح ولا في الخلفية، وحالات غير
///   مسجل/جاهز/جارٍ/نجاح بوقت/فشل مصنّف آمن مع إعادة محاولة.
/// - فشل آمن وإعادة محاولة آمنة: أي فشل شبكة/مهلة/خادم قبل اكتمال
///   الدفع يترك المحلي وحالة المزامنة كما هما؛ الدفع نفسه
///   idempotent (upsert/delete بمفاتيح أساسية) فيُعاد كله بأمان.
/// - بيانات خادم مشوّهة أو نوع/كيان غير معروف (إصدار مستقبلي)
///   تُرفض كاملة قبل أي مساس بالمحلي ([ProgressSyncErrorKind.invalidServerData]).
///   حالة مزامنة محلية تالفة/إصدار غير معروف تفشل مغلقة أيضًا
///   حتى إعادة ضبط صريحة، لأن التخمين قد يرفع تقدم حساب إلى آخر.
///
/// حدّ صريح: لم تُختبر هذه الطبقة ضد Supabase حي بعد، وإن كان
/// المخطط (٨ جداول) مطبقًا على المشروع الحي. الاختبارات وهمية
/// بالكامل (منفذ بعيد وHTTP محقونان). لا ادعاء مزامنة إنتاجية
/// عاملة قبل اختبار RLS بمستخدمين حقيقيين
/// (supabase/RLS-REAL-USERS.md، جاهز ولم يُشغَّل) واختبار حي
/// بمستخدمين وجهازين (docs/progress-sync.md).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'account_auth.dart';
import 'local_store.dart';
import 'plan_stats_sync.dart';
import 'safe_prefs.dart';

/// نوع علامة آية كما في قيد `ayah_marks.kind` خادميًا.
enum ProgressMarkKind {
  memorized('memorized'),
  bookmark('bookmark');

  const ProgressMarkKind(this.wireName);

  final String wireName;

  static ProgressMarkKind? fromWireName(Object? value) => switch (value) {
    'memorized' => ProgressMarkKind.memorized,
    'bookmark' => ProgressMarkKind.bookmark,
    _ => null,
  };
}

/// علامة واحدة: موضع + نوع. مفتاح الشاهد الخادمي `surah:ayah:kind`.
class ProgressMark {
  const ProgressMark({required this.position, required this.kind});

  final AyahPosition position;
  final ProgressMarkKind kind;

  String get entityKey => '${position.key}:${kind.wireName}';

  static ProgressMark? fromEntityKey(String key) {
    if (key.length > 32) return null;
    final parts = key.split(':');
    if (parts.length != 3) return null;
    final position = AyahPosition.fromKey('${parts[0]}:${parts[1]}');
    final kind = ProgressMarkKind.fromWireName(parts[2]);
    if (position == null || kind == null) return null;
    return ProgressMark(position: position, kind: kind);
  }

  @override
  bool operator ==(Object other) =>
      other is ProgressMark && other.position == position && other.kind == kind;

  @override
  int get hashCode => Object.hash(position, kind);

  @override
  String toString() => 'ProgressMark($entityKey)';
}

/// لقطة تقدم قابلة للمقارنة والدمج (نسخة من [LocalState] بلا
/// مراجع حية، فلا تتغير أثناء المزامنة من تحت المحرك).
class ProgressSnapshot {
  ProgressSnapshot({
    Set<AyahPosition>? memorized,
    Set<AyahPosition>? bookmarks,
    this.lastPosition,
  }) : memorized = memorized ?? <AyahPosition>{},
       bookmarks = bookmarks ?? <AyahPosition>{};

  factory ProgressSnapshot.fromLocalState(LocalState state) => ProgressSnapshot(
    memorized: {...state.memorized},
    bookmarks: {...state.bookmarks},
    lastPosition: state.lastPosition,
  );

  final Set<AyahPosition> memorized;
  final Set<AyahPosition> bookmarks;
  final AyahPosition? lastPosition;

  Set<ProgressMark> get marks => {
    for (final p in memorized)
      ProgressMark(position: p, kind: ProgressMarkKind.memorized),
    for (final p in bookmarks)
      ProgressMark(position: p, kind: ProgressMarkKind.bookmark),
  };

  LocalState toLocalState() => LocalState(
    lastPosition: lastPosition,
    bookmarks: {...bookmarks},
    memorized: {...memorized},
  );

  Map<String, dynamic> toJson() => {
    'memorized': [for (final p in _sorted(memorized)) p.key],
    'bookmarks': [for (final p in _sorted(bookmarks)) p.key],
    'lastPosition': lastPosition?.toJson(),
  };

  /// فك صارم لحالة المزامنة المحلية: أي انحراف = null (فشل مغلق)،
  /// لا إنقاذ جزئي هنا لأن قاعدة ناقصة قد تبعث محذوفًا أو تحذف
  /// تقدمًا. يختلف هذا قصدًا عن [LocalState.decode] المتسامح.
  static ProgressSnapshot? fromJsonStrict(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    Set<AyahPosition>? positions(String key) {
      final raw = json[key];
      if (raw is! List || raw.length > LocalState.totalAyahs) return null;
      final out = <AyahPosition>{};
      for (final entry in raw) {
        if (entry is! String) return null;
        final position = AyahPosition.fromKey(entry);
        if (position == null || !out.add(position)) return null;
      }
      return out;
    }

    final memorized = positions('memorized');
    final bookmarks = positions('bookmarks');
    if (memorized == null || bookmarks == null) return null;
    final rawPosition = json['lastPosition'];
    AyahPosition? lastPosition;
    if (rawPosition != null) {
      lastPosition = AyahPosition.fromJson(rawPosition);
      if (lastPosition == null) return null;
    }
    return ProgressSnapshot(
      memorized: memorized,
      bookmarks: bookmarks,
      lastPosition: lastPosition,
    );
  }

  static List<AyahPosition> _sorted(Set<AyahPosition> positions) =>
      positions.toList()..sort(
        (a, b) => a.surah != b.surah
            ? a.surah.compareTo(b.surah)
            : a.ayah.compareTo(b.ayah),
      );

  @override
  bool operator ==(Object other) =>
      other is ProgressSnapshot &&
      other.lastPosition == lastPosition &&
      setEquals(other.memorized, memorized) &&
      setEquals(other.bookmarks, bookmarks);

  @override
  int get hashCode => Object.hash(
    lastPosition,
    Object.hashAllUnordered(memorized),
    Object.hashAllUnordered(bookmarks),
  );
}

/// ما على الخادم الآن لصاحب الحساب، بعد تحقق صارم في المحوّل.
class RemoteProgress {
  const RemoteProgress({
    required this.marks,
    required this.markServerUpdatedAt,
    required this.tombstones,
    required this.hasReadingStateRow,
    required this.lastPosition,
    required this.lastPositionClientUpdatedAt,
  });

  static const empty = RemoteProgress(
    marks: {},
    markServerUpdatedAt: {},
    tombstones: {},
    hasReadingStateRow: false,
    lastPosition: null,
    lastPositionClientUpdatedAt: null,
  );

  final Set<ProgressMark> marks;

  /// `updated_at` الخادمي لكل علامة (ساعة الخادم، يقارن بشواهد
  /// الحذف الخادمية فقط — لا بساعة الجهاز).
  final Map<ProgressMark, DateTime> markServerUpdatedAt;

  /// شواهد حذف: علامة -> `deleted_at` الخادمي.
  final Map<ProgressMark, DateTime> tombstones;

  final bool hasReadingStateRow;
  final AyahPosition? lastPosition;

  /// `client_updated_at` لموضع القراءة كما كتبه الجهاز الكاتب؛
  /// يستعمل فقط لحسم تعارض موضع غيّره الطرفان، مع علم أن ساعات
  /// الأجهزة قد تنحرف (الموضع منخفض المخاطر، لا تقدم يضيع به).
  final DateTime? lastPositionClientUpdatedAt;
}

/// دفعة دفع واحدة محسوبة من الدمج. كل عملية idempotent بمفتاح
/// أساسي، فإعادة الدفعة كاملة بعد فشل جزئي آمنة.
class ProgressPush {
  const ProgressPush({
    this.upsertMarks = const {},
    this.deleteMarks = const {},
    this.upsertTombstones = const {},
    this.deleteTombstones = const {},
    this.pushReadingState = false,
    this.lastPosition,
  });

  final Set<ProgressMark> upsertMarks;
  final Set<ProgressMark> deleteMarks;
  final Set<ProgressMark> upsertTombstones;
  final Set<ProgressMark> deleteTombstones;

  /// ادفع صف موضع القراءة (قيمته [lastPosition]، قد تكون null
  /// بمعنى مسح صريح). false = الخادم يحمل المدمج أصلًا.
  final bool pushReadingState;
  final AyahPosition? lastPosition;

  bool get isEmpty =>
      upsertMarks.isEmpty &&
      deleteMarks.isEmpty &&
      upsertTombstones.isEmpty &&
      deleteTombstones.isEmpty &&
      !pushReadingState;
}

/// اعتمادا طلب واحد: معرّف صاحب الحساب + توكن وصول قصير العمر.
/// التوكن سر: لا يُطبع ولا يُحفظ في هذه الطبقة.
class ProgressSyncCredentials {
  const ProgressSyncCredentials({
    required this.userId,
    required this.accessToken,
  });

  final String userId;
  final String accessToken;

  @override
  String toString() => 'ProgressSyncCredentials(userId: $userId, token: ***)';
}

/// تصنيف فشل المزامنة للعرض والقرار، بلا نص خادمي خام أبدًا.
enum ProgressSyncErrorKind {
  /// البناء بلا إعداد Supabase: خامل، لا شبكة.
  notConfigured,

  /// لا جلسة صالحة (ضيف/منتهية): لا شبكة، المحلي كامل.
  notSignedIn,

  /// حالة المزامنة المحلية مربوطة بحساب آخر: رفض قبل الشبكة حتى
  /// لا يُرفع تقدم حساب إلى حساب آخر على الجهاز نفسه.
  accountMismatch,

  /// حالة مزامنة محلية تالفة أو إصدار غير معروف: فشل مغلق حتى
  /// إعادة ضبط صريحة ([ProgressSyncEngine.resetSyncState]).
  localSyncStateInvalid,

  /// شبكة/مهلة/نقل: المحلي سليم، أعد المحاولة.
  network,

  /// حد معدل خادمي (429).
  rateLimited,

  /// رفض مصادقة/صلاحية (401/403): الجلسة تحتاج تجديدًا/دخولًا.
  unauthorized,

  /// خطأ خادم (5xx أو رد غير متوقع الشكل من حيث الحالة).
  server,

  /// بيانات خادم مشوّهة/نوع أو كيان غير معروف/مالك مختلف/حجم
  /// مفرط: رُفضت كاملة والمحلي لم يُمسّ.
  invalidServerData,

  /// فشل حفظ محلي بعد دفع ناجح أو قبله: إعادة المزامنة تتقارب
  /// بأمان (الدفع idempotent والقاعدة القديمة لا تفقد تقدمًا).
  localStorage,

  /// جداول الخطة/الإحصاءات غير موجودة خادميًا بعد (هجرتها لم
  /// تُطبق): الأساسية نجحت والموسّعة معلّقة معلنة، لا فشل كلي.
  planStatsUnavailable,

  /// خطة الحفظ المحلية حاضرة لكن تالفة/مجهولة الشكل: جزء
  /// الخطة وحده يفشل مغلقًا ولا يُرفع ولا يُدهس.
  localPlanInvalid,

  /// خطة محلية أكبر من سقف المزامنة المعلن: تبقى محلية كاملة
  /// ولا تُزامَن حتى تصغر (حدّ في plan_stats_sync.dart).
  planTooLarge,
}

class ProgressSyncException implements Exception {
  const ProgressSyncException(this.kind);

  final ProgressSyncErrorKind kind;

  @override
  String toString() => 'ProgressSyncException(${kind.name})';
}

/// منفذ الخادم البعيد: الواجهة الوحيدة التي يعرفها المحرك.
/// التنفيذ الإنتاجي [SupabaseProgressSyncRemote]؛ الاختبارات
/// وهمية بلا شبكة. التنفيذ ملزم بالتحقق الصارم من بيانات
/// الخادم قبل إعادتها، وبرمي [ProgressSyncException] مصنّفة.
abstract interface class ProgressSyncRemote {
  bool get isConfigured;

  Future<RemoteProgress> fetch(ProgressSyncCredentials credentials);

  Future<void> push(ProgressSyncCredentials credentials, ProgressPush push);
}

/// ما على الخادم من خطة، بعد تحقق صارم في المحوّل.
class RemotePlan {
  const RemotePlan({
    required this.hasRow,
    required this.snapshot,
    required this.clientUpdatedAt,
  });

  static const absent = RemotePlan(
    hasRow: false,
    snapshot: null,
    clientUpdatedAt: null,
  );

  final bool hasRow;
  final HifzPlanSyncSnapshot? snapshot;

  /// طابع كاتب الخطة كما كتبه الجهاز الكاتب؛ لحسم تعارض
  /// إعدادات غيّرها الطرفان فقط (ساعات أجهزة قد تنحرف).
  final DateTime? clientUpdatedAt;
}

/// منفذ الخطة/الإحصاءات البعيد، منفصل عن الأساسي حتى يفشل
/// جزؤه وحده (جداول غير مطبقة مثلًا) دون إسقاط مزامنة
/// العلامات. التنفيذ الإنتاجي [SupabaseProgressSyncRemote]
/// نفسه؛ الاختبارات وهمية. غياب الجدول يُرمى
/// [ProgressSyncErrorKind.planStatsUnavailable] لا خطأ خادم عام.
abstract interface class PlanStatsSyncRemote {
  Future<RemotePlan> fetchPlan(ProgressSyncCredentials credentials);

  /// دفع خطة مدمجة، أو حذف صفها إن كانت null (حذف منتشر).
  Future<void> pushPlan(
    ProgressSyncCredentials credentials,
    HifzPlanSyncSnapshot? snapshot,
  );

  Future<SafeStatsSnapshot> fetchStats(ProgressSyncCredentials credentials);

  Future<void> pushStats(
    ProgressSyncCredentials credentials,
    SafeStatsPush push,
  );
}

/// منفذ التقدم المحلي الذي يقرأه المحرك ويكتبه عند الدمج.
abstract interface class LocalProgressPort {
  Future<LocalState> load();
  Future<void> save(LocalState state);
}

/// ربط بمتحكم الحالة المحلية الحي حتى لا تبقى نسخته في الذاكرة
/// قديمة بعد كتابة المزامنة (وإلا مسحها أول تبديل تالٍ).
class ControllerLocalProgressPort implements LocalProgressPort {
  const ControllerLocalProgressPort(this._controller);

  final LocalStateController _controller;

  @override
  Future<LocalState> load() async {
    final state = await _controller.load();
    // نسخة عميقة: الحالة الحية قد تتغير أثناء المزامنة، والمحرك
    // يقارن لقطته بما قبل الحفظ لحماية تعديلات المستخدم الطارئة.
    return ProgressSnapshot.fromLocalState(state).toLocalState();
  }

  @override
  Future<void> save(LocalState state) => _controller.replaceState(state);
}

/// قاعدة دمج المرحلة الموسّعة (خطة/إحصاءات) داخل حالة
/// المزامنة. كل جزء يتقدم وحده عند نجاحه: فشل الخطة لا يجمّد
/// قاعدة الإحصاءات والعكس. لا إشارات AI ولا ملحوظات أخطاء
/// فيها أصلًا لأن لقطاتها منقّاة/مجمّعة (plan_stats_sync.dart).
class ExtendedSyncBase {
  const ExtendedSyncBase({
    this.planSynced = false,
    this.planBase,
    this.statsBase,
    this.observedPlanHash,
    this.observedPlanAt,
  });

  /// هل نجحت مزامنة خطة مرة؟ يميّز «لا خطة متفق عليها» عن
  /// «لم تُزامَن الخطة بعد» (أول مزامنة موسّعة).
  final bool planSynced;
  final HifzPlanSyncSnapshot? planBase;

  /// قاعدة الإحصاءات؛ null = لم تُزامَن بعد.
  final SafeStatsSnapshot? statsBase;

  /// بصمة آخر خطة محلية مرصودة ووقت أول رصدها، تقدير حدّي
  /// أعلى لوقت تغييرها لحسم تعارض إعدادات الطرفين.
  final String? observedPlanHash;
  final DateTime? observedPlanAt;

  ExtendedSyncBase copyWith({
    bool? planSynced,
    HifzPlanSyncSnapshot? planBase,
    bool clearPlanBase = false,
    SafeStatsSnapshot? statsBase,
    String? observedPlanHash,
    bool clearObservedPlan = false,
    DateTime? observedPlanAt,
  }) => ExtendedSyncBase(
    planSynced: planSynced ?? this.planSynced,
    planBase: clearPlanBase ? null : (planBase ?? this.planBase),
    statsBase: statsBase ?? this.statsBase,
    observedPlanHash: clearObservedPlan
        ? null
        : (observedPlanHash ?? this.observedPlanHash),
    observedPlanAt: clearObservedPlan
        ? null
        : (observedPlanAt ?? this.observedPlanAt),
  );

  @override
  bool operator ==(Object other) =>
      other is ExtendedSyncBase &&
      other.planSynced == planSynced &&
      other.planBase == planBase &&
      other.statsBase == statsBase &&
      other.observedPlanHash == observedPlanHash &&
      other.observedPlanAt == observedPlanAt;

  @override
  int get hashCode => Object.hash(
    planSynced,
    planBase,
    statsBase,
    observedPlanHash,
    observedPlanAt,
  );

  Map<String, dynamic> toJson() => {
    'planSynced': planSynced,
    'plan': planBase?.canonical,
    'stats': statsBase?.toJson(),
    'observedPlanHash': observedPlanHash,
    'observedPlanAt': observedPlanAt?.toUtc().toIso8601String(),
  };

  static ExtendedSyncBase? fromJsonStrict(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    const allowed = {
      'planSynced',
      'plan',
      'stats',
      'observedPlanHash',
      'observedPlanAt',
    };
    if (!raw.keys.every(allowed.contains)) return null;
    final planSynced = raw['planSynced'];
    if (planSynced is! bool) return null;
    HifzPlanSyncSnapshot? planBase;
    if (raw['plan'] != null) {
      final canonical = raw['plan'];
      if (canonical is! String || canonical.length > kPlanSyncMaxBytes) {
        return null;
      }
      planBase = HifzPlanSyncSnapshot.fromLocalRaw(canonical);
      // القاعدة قانونية بالبناء؛ أي انحراف عن القانوني تلف.
      if (planBase == null || planBase.canonical != canonical) return null;
      if (!planSynced) return null;
    }
    SafeStatsSnapshot? statsBase;
    if (raw['stats'] != null) {
      statsBase = SafeStatsSnapshot.fromJsonStrict(raw['stats']);
      if (statsBase == null) return null;
    }
    final observedHash = raw['observedPlanHash'];
    if (observedHash != null &&
        (observedHash is! String ||
            observedHash.isEmpty ||
            observedHash.length > 32)) {
      return null;
    }
    DateTime? observedAt;
    if (raw['observedPlanAt'] != null) {
      observedAt = _parseTimestamp(raw['observedPlanAt']);
      if (observedAt == null) return null;
    }
    return ExtendedSyncBase(
      planSynced: planSynced,
      planBase: planBase,
      statsBase: statsBase,
      observedPlanHash: observedHash as String?,
      observedPlanAt: observedAt,
    );
  }
}

/// حالة المزامنة المحلية الدائمة: ربط الحساب وقاعدة الدمج.
/// لا أسرار فيها (معرّف حساب وتقدم وطوابع فقط).
class ProgressSyncState {
  const ProgressSyncState({
    required this.ownerId,
    required this.base,
    required this.knownTombstones,
    required this.lastSyncAt,
    required this.observedPosition,
    required this.observedPositionAt,
    this.extended,
  });

  /// v2 أضاف قاعدة الخطة/الإحصاءات؛ v1 يُقرأ ويُرقّى عند
  /// أول حفظ، وغياب قاعدته الموسّعة = أول مزامنة موسّعة.
  static const int currentVersion = 2;

  /// الحساب الذي تخصه القاعدة؛ اختلافه عن الجلسة = رفض كامل.
  final String ownerId;

  /// لقطة آخر مزامنة ناجحة: ما اتفق عليه المحلي والخادم عندها.
  final ProgressSnapshot base;

  /// شواهد الحذف التي كانت معروفة عند القاعدة، لتمييز شاهد جديد
  /// (حذف من جهاز آخر بعد القاعدة) عن شاهد قديم تجاوزه اتفاق
  /// لاحق على وجود العلامة — بلا مقارنة ساعات جهاز بخادم.
  final Set<ProgressMark> knownTombstones;

  final DateTime lastSyncAt;

  /// آخر موضع محلي رصده المحرك ووقت أول رصد لهذه القيمة؛ تقدير
  /// حدّي أعلى لوقت تغيير الموضع محليًا لحسم تعارض الطرفين.
  final AyahPosition? observedPosition;
  final DateTime? observedPositionAt;

  /// قاعدة المرحلة الموسّعة؛ null قبل أول مزامنة موسّعة ناجحة
  /// جزئيًا على الأقل (أو حالة v1 لم تُرقَّ بعد).
  final ExtendedSyncBase? extended;

  String encode() => jsonEncode({
    'v': currentVersion,
    'ownerId': ownerId,
    'base': base.toJson(),
    'knownTombstones': [
      for (final m
          in knownTombstones.toList()
            ..sort((a, b) => a.entityKey.compareTo(b.entityKey)))
        m.entityKey,
    ],
    'lastSyncAt': lastSyncAt.toUtc().toIso8601String(),
    'observedPosition': observedPosition?.toJson(),
    'observedPositionAt': observedPositionAt?.toUtc().toIso8601String(),
    if (extended != null) 'extended': extended!.toJson(),
  });

  /// فك صارم: إصدار غير معروف أو أي انحراف = null. v1 وv2
  /// مقبولان؛ ما عداهما فشل مغلق كالمعتاد.
  static ProgressSyncState? decodeStrict(String? raw) {
    if (raw == null || raw.isEmpty || raw.length > 12 * 1024 * 1024) {
      return null;
    }
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic>) return null;
      if (json['v'] != 1 && json['v'] != currentVersion) return null;
      if (json['v'] == 1 && json.containsKey('extended')) return null;
      final ownerId = json['ownerId'];
      if (ownerId is! String ||
          ownerId.isEmpty ||
          ownerId.length > 128 ||
          ownerId.contains(RegExp(r'\s'))) {
        return null;
      }
      final base = ProgressSnapshot.fromJsonStrict(json['base']);
      if (base == null) return null;
      final rawTombstones = json['knownTombstones'];
      if (rawTombstones is! List ||
          rawTombstones.length > LocalState.totalAyahs * 2) {
        return null;
      }
      final tombstones = <ProgressMark>{};
      for (final entry in rawTombstones) {
        if (entry is! String) return null;
        final mark = ProgressMark.fromEntityKey(entry);
        if (mark == null || !tombstones.add(mark)) return null;
      }
      final lastSyncAt = _parseTimestamp(json['lastSyncAt']);
      if (lastSyncAt == null) return null;
      AyahPosition? observedPosition;
      if (json['observedPosition'] != null) {
        observedPosition = AyahPosition.fromJson(json['observedPosition']);
        if (observedPosition == null) return null;
      }
      DateTime? observedPositionAt;
      if (json['observedPositionAt'] != null) {
        observedPositionAt = _parseTimestamp(json['observedPositionAt']);
        if (observedPositionAt == null) return null;
      }
      ExtendedSyncBase? extended;
      if (json['extended'] != null) {
        extended = ExtendedSyncBase.fromJsonStrict(json['extended']);
        if (extended == null) return null;
      }
      return ProgressSyncState(
        ownerId: ownerId,
        base: base,
        knownTombstones: tombstones,
        lastSyncAt: lastSyncAt,
        observedPosition: observedPosition,
        observedPositionAt: observedPositionAt,
        extended: extended,
      );
    } catch (_) {
      return null;
    }
  }
}

DateTime? _parseTimestamp(Object? value) {
  if (value is! String || value.isEmpty || value.length > 64) return null;
  return DateTime.tryParse(value)?.toUtc();
}

/// هامش انحراف ساعة مقبول لطابع كاتب من جهاز آخر. طابع أبعد
/// من ذلك في المستقبل (ساعة جهاز مضبوطة خطأً أو صف مصنع)
/// لا يصلح حكمًا في تعارض موضع/إعدادات خطة: كان يفوز على
/// كل تعديل حقيقي لاحق حتى يبلغه الزمن، فيجمّد الموضع أو
/// الإعدادات عند قيمة قديمة. يُعامل كطابع غائب (قواعد
/// الغياب القائمة تحسم للمحلي) بدل رفض المزامنة كلها.
const Duration kSyncClockSkewTolerance = Duration(minutes: 5);

bool _isImplausiblyFuture(DateTime at, DateTime now) =>
    at.isAfter(now.toUtc().add(kSyncClockSkewTolerance));

/// نتيجة قراءة حالة المزامنة المحلية: غائبة (أول مزامنة) أو
/// حاضرة سليمة أو تالفة/غير معروفة الإصدار (فشل مغلق).
sealed class ProgressSyncStateLoad {
  const ProgressSyncStateLoad();
}

class ProgressSyncStateAbsent extends ProgressSyncStateLoad {
  const ProgressSyncStateAbsent();
}

class ProgressSyncStatePresent extends ProgressSyncStateLoad {
  const ProgressSyncStatePresent(this.state);
  final ProgressSyncState state;
}

class ProgressSyncStateInvalid extends ProgressSyncStateLoad {
  const ProgressSyncStateInvalid();
}

abstract interface class ProgressSyncStateStore {
  Future<ProgressSyncStateLoad> load();
  Future<void> save(ProgressSyncState state);
  Future<void> clear();
}

/// مخزن حالة المزامنة في SharedPreferences. المفتاح مسجل في
/// سجل الخصوصية (settings.dart) فيظهر في الجرد ويشمله الحذف
/// الشامل والنسخة الاحتياطية (لا أسرار فيه، وربط الحساب يحمي
/// استعادة نسخة على حساب مختلف من الرفع الخاطئ).
class SharedPrefsProgressSyncStateStore implements ProgressSyncStateStore {
  static const String key = 'isghaa.progress_sync.v1';

  @override
  Future<ProgressSyncStateLoad> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = safePrefsString(prefs, key);
    if (raw == null) {
      // غائب فعلًا أم نوع خاطئ محفوظ؟ الثاني تلف لا أول مزامنة.
      return prefs.containsKey(key)
          ? const ProgressSyncStateInvalid()
          : const ProgressSyncStateAbsent();
    }
    final state = ProgressSyncState.decodeStrict(raw);
    return state == null
        ? const ProgressSyncStateInvalid()
        : ProgressSyncStatePresent(state);
  }

  @override
  Future<void> save(ProgressSyncState state) async {
    final prefs = await SharedPreferences.getInstance();
    // قاعدة مزامنة لم تصل القرص لا تُعلن محفوظة: المزامنة
    // التالية كانت ستقرأ القاعدة القديمة وتعيد دفع/حذف ما
    // حُسم، أو تظن التطبيق المحلي تمّ وهو لم يتم.
    if (!await prefs.setString(key, state.encode())) {
      throw StateError('progress sync state save failed');
    }
  }

  @override
  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.remove(key)) {
      throw StateError('progress sync state clear failed');
    }
  }
}

/// مخزن ذاكرة للاختبارات والمعاينات.
class MemoryProgressSyncStateStore implements ProgressSyncStateStore {
  MemoryProgressSyncStateStore([this._raw]);

  String? _raw;
  int saveCount = 0;

  @override
  Future<ProgressSyncStateLoad> load() async {
    final raw = _raw;
    if (raw == null) return const ProgressSyncStateAbsent();
    final state = ProgressSyncState.decodeStrict(raw);
    return state == null
        ? const ProgressSyncStateInvalid()
        : ProgressSyncStatePresent(state);
  }

  @override
  Future<void> save(ProgressSyncState state) async {
    saveCount++;
    _raw = state.encode();
  }

  @override
  Future<void> clear() async => _raw = null;
}

/// مصدر موضع القراءة المدمج، للعرض والاختبار بلا محتوى.
enum ProgressPositionSource {
  unchanged,
  local,
  remote,
  conflictLocalWon,
  conflictRemoteWon,
}

/// نتيجة دمج نقي: اللقطة المدمجة ودفعة الدفع وإحصاءات عدّ فقط.
class ProgressMergeResult {
  const ProgressMergeResult({
    required this.merged,
    required this.push,
    required this.knownTombstonesAfter,
    required this.pulledMarks,
    required this.pushedMarks,
    required this.deletedLocally,
    required this.deletedRemotely,
    required this.positionSource,
  });

  final ProgressSnapshot merged;
  final ProgressPush push;

  /// شواهد معروفة بعد نجاح الدفع، لقاعدة المزامنة التالية.
  final Set<ProgressMark> knownTombstonesAfter;

  /// علامات وصلت من الخادم لم تكن محليًا.
  final int pulledMarks;

  /// علامات محلية تُرفع (جديدة أو إعادة إضافة).
  final int pushedMarks;

  /// علامات حُذفت محليًا احترامًا لحذف جهاز آخر.
  final int deletedLocally;

  /// علامات تُحذف خادميًا احترامًا لحذف محلي.
  final int deletedRemotely;

  final ProgressPositionSource positionSource;
}

/// الدمج الحتمي. [base] null = أول مزامنة لهذا الجهاز/الحساب.
///
/// قواعد العلامات (محفوظة/مرجعية، لكل علامة على حدة):
/// - أول مزامنة: اتحاد المحلي والخادم (لا فقدان تقدم ضيف ولا
///   حساب). شاهد حذف خادمي بلا صف لا يحذف علامة محلية في أول
///   مزامنة — قد يُبعث حذف سابق لانضمام هذا الجهاز، وهو ثمن
///   مقصود لأولوية عدم الفقدان؛ يُنظّف الشاهد عند الدفع.
/// - بعد قاعدة، ثلاثي لكل علامة (قاعدة/محلي/خادم):
///   موجودة عند الطرفين = تبقى. محلي فقط ولم تكن في القاعدة =
///   إضافة محلية تُرفع. خادم فقط ولم تكن في القاعدة = إضافة
///   جهاز آخر تُنزّل. محلي فقط وكانت في القاعدة = حذفها جهاز
///   آخر فتُحذف محليًا (إلا إن كان شاهدها معروفًا عند القاعدة
///   أصلًا، فهو قديم تجاوزه اتفاق وجودها: تُعاد رفعًا ويُنظّف).
///   خادم فقط وكانت في القاعدة = حذف محلي فيُحذف صفها خادميًا
///   ويُدفع شاهد. غائبة عند الطرفين وكانت في القاعدة = حذف
///   مزدوج، يُضمن شاهدها خادميًا.
/// - حذف مقابل إعادة إضافة بين مزامنتين على جهازين لا يُميَّز
///   ثلاثيًا عن حذف مقابل بقاء؛ الحذف الصريح يفوز حتميًا (قاعدة
///   قياسية)، والمستخدم يستطيع إعادة التعليم — لا تقدم يضيع
///   بصمت لأن الحذف كان فعلًا صريحًا على جهاز ما.
/// - صف وشاهد معًا خادميًا: الأحدث بطابع الخادم يفوز، والتعادل
///   للحذف؛ إن فاز الصف نُظّف الشاهد.
///
/// قواعد موضع القراءة:
/// - غيّره طرف واحد عن القاعدة = يفوز ذلك الطرف (بما فيه مسح).
/// - غيّره الطرفان لقيمتين مختلفتين = الأحدث بطابع كاتب الموضع
///   ([localPositionChangedAt] تقدير رصد محلي مقابل
///   `client_updated_at` الخادمي)؛ التعادل أو غياب الطابع
///   المحلي للخادم، وغياب طابع الخادم للمحلي. الموضع وحده
///   خاضع لساعات الأجهزة؛ العلامات لا تعتمد عليها.
/// - أول مزامنة وموضعان مختلفان: الخادمي إن كان له طابع كتابة،
///   وإلا المحلي (تقدم الضيف على هذا الجهاز لا يُدفن بصمت).
ProgressMergeResult mergeProgress({
  required ProgressSnapshot? base,
  required Set<ProgressMark> knownTombstones,
  required ProgressSnapshot local,
  required RemoteProgress remote,
  required DateTime? localPositionChangedAt,
}) {
  final localMarks = local.marks;
  final baseMarks = base?.marks ?? const <ProgressMark>{};

  // صف خادمي يغلبه شاهد أحدث منه أو مساوٍ له: يُعامل غائبًا.
  final effectiveRemoteMarks = <ProgressMark>{};
  for (final mark in remote.marks) {
    final tombstoneAt = remote.tombstones[mark];
    final rowAt = remote.markServerUpdatedAt[mark];
    if (tombstoneAt != null && (rowAt == null || !rowAt.isAfter(tombstoneAt))) {
      continue;
    }
    effectiveRemoteMarks.add(mark);
  }

  final mergedMarks = <ProgressMark>{};
  final upsertMarks = <ProgressMark>{};
  final deleteMarks = <ProgressMark>{};
  final upsertTombstones = <ProgressMark>{};
  final deleteTombstones = <ProgressMark>{};
  var pulled = 0;
  var pushed = 0;
  var deletedLocally = 0;
  var deletedRemotely = 0;

  final all = {...localMarks, ...effectiveRemoteMarks, ...baseMarks};
  for (final mark in all) {
    final inLocal = localMarks.contains(mark);
    final inRemote = effectiveRemoteMarks.contains(mark);
    final inBase = baseMarks.contains(mark);
    final hasTombstone = remote.tombstones.containsKey(mark);
    final tombstoneKnownAtBase = knownTombstones.contains(mark);

    final bool present;
    if (base == null) {
      present = inLocal || inRemote;
    } else if (inLocal && inRemote) {
      present = true;
    } else if (inLocal && !inRemote) {
      // إضافة محلية، أو حذف خادمي، أو شاهد قديم معروف عند القاعدة.
      present = !inBase || (hasTombstone && tombstoneKnownAtBase);
      if (!present) deletedLocally++;
    } else if (!inLocal && inRemote) {
      present = !inBase;
      if (!present) deletedRemotely++;
    } else {
      present = false; // حذف مزدوج أو غياب تام
    }

    if (present) {
      mergedMarks.add(mark);
      if (!inRemote) {
        upsertMarks.add(mark);
        pushed++;
      } else if (!inLocal) {
        pulled++;
      }
      if (hasTombstone) deleteTombstones.add(mark);
    } else {
      if (inRemote) deleteMarks.add(mark);
      // شاهد لكل حذف مؤكد لم يصل الخادم بعد، حتى لا يبعثه جهاز
      // ثالث لم يرَ الحذف. لا شاهد لعلامة لم توجد قط في القاعدة
      // ولا على الخادم (لا شيء لينتشر).
      if ((inBase || inRemote) && !hasTombstone) {
        upsertTombstones.add(mark);
      }
    }
  }

  // موضع القراءة.
  final localPosition = local.lastPosition;
  final remotePosition = remote.lastPosition;
  final AyahPosition? mergedPosition;
  final ProgressPositionSource positionSource;
  if (localPosition == remotePosition) {
    mergedPosition = localPosition;
    positionSource = ProgressPositionSource.unchanged;
  } else if (base == null) {
    if (localPosition == null) {
      mergedPosition = remotePosition;
      positionSource = ProgressPositionSource.remote;
    } else if (remotePosition == null ||
        remote.lastPositionClientUpdatedAt == null) {
      mergedPosition = localPosition;
      positionSource = ProgressPositionSource.local;
    } else {
      mergedPosition = remotePosition;
      positionSource = ProgressPositionSource.conflictRemoteWon;
    }
  } else if (localPosition == base.lastPosition) {
    mergedPosition = remotePosition;
    positionSource = ProgressPositionSource.remote;
  } else if (remotePosition == base.lastPosition) {
    mergedPosition = localPosition;
    positionSource = ProgressPositionSource.local;
  } else {
    final remoteAt = remote.lastPositionClientUpdatedAt;
    final localWins =
        remoteAt == null ||
        (localPositionChangedAt != null &&
            localPositionChangedAt.isAfter(remoteAt));
    mergedPosition = localWins ? localPosition : remotePosition;
    positionSource = localWins
        ? ProgressPositionSource.conflictLocalWon
        : ProgressPositionSource.conflictRemoteWon;
  }
  final pushReadingState =
      mergedPosition != remotePosition ||
      (!remote.hasReadingStateRow && mergedPosition != null);

  final merged = ProgressSnapshot(
    memorized: {
      for (final m in mergedMarks)
        if (m.kind == ProgressMarkKind.memorized) m.position,
    },
    bookmarks: {
      for (final m in mergedMarks)
        if (m.kind == ProgressMarkKind.bookmark) m.position,
    },
    lastPosition: mergedPosition,
  );

  final knownAfter = {...remote.tombstones.keys, ...upsertTombstones}
    ..removeAll(deleteTombstones);

  return ProgressMergeResult(
    merged: merged,
    push: ProgressPush(
      upsertMarks: upsertMarks,
      deleteMarks: deleteMarks,
      upsertTombstones: upsertTombstones,
      deleteTombstones: deleteTombstones,
      pushReadingState: pushReadingState,
      lastPosition: mergedPosition,
    ),
    knownTombstonesAfter: knownAfter,
    pulledMarks: pulled,
    pushedMarks: pushed,
    deletedLocally: deletedLocally,
    deletedRemotely: deletedRemotely,
    positionSource: positionSource,
  );
}

/// نتيجة مزامنة ناجحة (عدّات وحالة فقط، بلا محتوى تقدم).
/// نتيجة المرحلة الموسّعة (خطة/إحصاءات) داخل مزامنة نجحت
/// أساسيتها. كل جزء خطؤه المصنّف وحده؛ null خطأ = نجح الجزء.
/// عدّات وحالة فقط، بلا محتوى خطة أو إحصاءات.
class PlanStatsSyncOutcome {
  const PlanStatsSyncOutcome({
    this.planError,
    this.statsError,
    this.planPushed = false,
    this.planPulled = false,
    this.planSettingsSource,
    this.statsRowsPushed = 0,
    this.statsRowsPulled = 0,
  });

  final ProgressSyncErrorKind? planError;
  final ProgressSyncErrorKind? statsError;
  final bool planPushed;
  final bool planPulled;
  final PlanSettingsSource? planSettingsSource;
  final int statsRowsPushed;
  final int statsRowsPulled;

  bool get hasFailure => planError != null || statsError != null;

  /// أول خطأ للعرض المختصر؛ التفصيل في الحقلين.
  ProgressSyncErrorKind? get firstError => planError ?? statsError;
}

class ProgressSyncOutcome {
  const ProgressSyncOutcome({
    required this.ownerId,
    required this.merge,
    required this.syncedAt,
    required this.localEditPreserved,
    required this.firstSync,
    this.extended,
  });

  /// صاحب الحساب الذي تخصه النتيجة؛ لا يُعرض، ويستعمل فقط حتى
  /// لا تظهر نتيجة/وقت حساب لحساب آخر سجّل على الجهاز نفسه.
  final String ownerId;

  final ProgressMergeResult merge;
  final DateTime syncedAt;

  /// هل غيّر المستخدم تقدمه أثناء المزامنة فحُفظ تعديله فوق
  /// دلتا الدمج للمزامنة التالية بدل دهسه؟
  final bool localEditPreserved;

  final bool firstSync;

  /// نتيجة الخطة/الإحصاءات؛ null إن لم يُربط المحرك بمنفذيها
  /// (اختبارات الأساسية وحدها). فشلها لا يلغي نجاح الأساسية
  /// ولا يُخفى عن الواجهة.
  final PlanStatsSyncOutcome? extended;
}

/// محرك المزامنة: جلب -> دمج -> دفع -> حفظ محلي وقاعدة.
/// ترتيب الحفظ مقصود: لا يُكتب المحلي ولا القاعدة قبل نجاح
/// الدفع، فأي فشل قبله يترك كل شيء كما كان وإعادة المحاولة
/// تعيد حساب الدفعة نفسها. فشل حفظ بعد دفع ناجح تتقارب معه
/// المزامنة التالية لأن الدفع idempotent والقاعدة القديمة مع
/// خادم مدمج ومحلي قديم/جديد تعيد إنتاج المدمج نفسه.
class ProgressSyncEngine {
  ProgressSyncEngine({
    required this._remote,
    required this._local,
    required this._stateStore,
    required this._credentialsProvider,
    this._extendedRemote,
    this._extendedLocal,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final ProgressSyncRemote _remote;
  final LocalProgressPort _local;
  final ProgressSyncStateStore _stateStore;

  /// منفذا المرحلة الموسّعة؛ غياب أحدهما = أساسية فقط كما
  /// قبل التوسيع (لا ادعاء مزامنة خطة/إحصاءات بلا ربط).
  final PlanStatsSyncRemote? _extendedRemote;
  final LocalPlanStatsPort? _extendedLocal;
  final Future<ProgressSyncCredentials?> Function() _credentialsProvider;
  final DateTime Function() _clock;

  Future<ProgressSyncOutcome>? _inFlight;

  // رصد موضع محلي داخل الجلسة لتحسين تقدير وقت تغييره حتى لو
  // فشلت مزامنة بين الرصد والحفظ الدائم.
  AyahPosition? _observedPosition;
  DateTime? _observedPositionAt;
  bool _hasObserved = false;

  bool get isSyncing => _inFlight != null;

  /// مزامنة واحدة؛ النداء المتزامن الثاني يشارك الجارية نفسها
  /// بدل سباق دفعين. يرمي [ProgressSyncException] مصنّفة، وعندها
  /// المحلي لم يُمسّ إلا في حالة [ProgressSyncErrorKind.localStorage]
  /// بعد دفع ناجح (موثقة أعلاه، وإعادة المحاولة تتقارب).
  Future<ProgressSyncOutcome> syncNow() {
    final running = _inFlight;
    if (running != null) return running;
    final future = _sync();
    _inFlight = future;
    return future.whenComplete(() {
      if (identical(_inFlight, future)) _inFlight = null;
    });
  }

  /// إعادة ضبط صريحة لحالة المزامنة (تلف/تبديل حساب بقرار
  /// المستخدم مستقبلًا في الواجهة). لا تمس التقدم المحلي ولا
  /// الخادم؛ المزامنة التالية أولى باتحاد بلا فقدان. تنبيه
  /// للواجهة: بعد إعادة الضبط قد يُرفع تقدم الجهاز الحالي إلى
  /// حساب مختلف، فلا تُعرض إلا بتأكيد صريح يشرح ذلك.
  Future<void> resetSyncState() => _stateStore.clear();

  /// رصد تغيير موضع محلي وقت حدوثه (ربط واجهة مستقبلي عند
  /// تغيير الموضع/إيقاف التطبيق) لتحسين تقدير وقت التغيير
  /// المستعمل في حسم تعارض موضع الطرفين. بلا ربط، يُرصد
  /// التغيير عند بدء المزامنة التالية كحدّ أعلى لوقته.
  void observeLocalPosition(AyahPosition? position) {
    if (!_hasObserved || _observedPosition != position) {
      _hasObserved = true;
      _observedPosition = position;
      _observedPositionAt = _clock().toUtc();
    }
  }

  Future<ProgressSyncStateLoad> loadState() => _stateStore.load();

  Future<ProgressSyncOutcome> _sync() async {
    if (!_remote.isConfigured) {
      throw const ProgressSyncException(ProgressSyncErrorKind.notConfigured);
    }
    ProgressSyncCredentials? credentials;
    try {
      credentials = await _credentialsProvider();
    } catch (_) {
      // فشل جلب جلسة (تجديد توكن شبكيًا مثلًا) لا يحجب المحلي
      // ولا يُسرّب تفاصيل؛ يعامل كفشل عابر قابل لإعادة المحاولة.
      throw const ProgressSyncException(ProgressSyncErrorKind.network);
    }
    if (credentials == null) {
      throw const ProgressSyncException(ProgressSyncErrorKind.notSignedIn);
    }
    final ProgressSyncStateLoad loaded;
    try {
      loaded = await _stateStore.load();
    } catch (_) {
      throw const ProgressSyncException(ProgressSyncErrorKind.localStorage);
    }
    final ProgressSyncState? state = switch (loaded) {
      ProgressSyncStateAbsent() => null,
      ProgressSyncStatePresent(:final state) => state,
      ProgressSyncStateInvalid() => throw const ProgressSyncException(
        ProgressSyncErrorKind.localSyncStateInvalid,
      ),
    };
    if (state != null && state.ownerId != credentials.userId) {
      throw const ProgressSyncException(ProgressSyncErrorKind.accountMismatch);
    }

    final LocalState localState;
    try {
      localState = await _local.load();
    } catch (_) {
      throw const ProgressSyncException(ProgressSyncErrorKind.localStorage);
    }
    final local = ProgressSnapshot.fromLocalState(localState);
    final localPositionChangedAt = _noteObservedPosition(local, state);

    final remote = await _remote.fetch(credentials);
    // إعادة تحقق الهوية قبل أي دفع: خروج/تبدّل حساب/مسح شامل
    // أثناء الجلب يوقف المزامنة قبل أن تُدفع بيانات أو تُطبق
    // محليًا في سياق حساب آخر. اعتماد طازج لنفس الحساب (تجديد
    // توكن) يحل محل القديم.
    credentials = await _revalidateCredentials(credentials);
    final merge = mergeProgress(
      base: state?.base,
      knownTombstones: state?.knownTombstones ?? const {},
      local: local,
      remote: remote,
      localPositionChangedAt: localPositionChangedAt,
    );

    if (!merge.push.isEmpty) {
      await _remote.push(credentials, merge.push);
    }
    // وقبل التطبيق المحلي وحفظ القاعدة أيضًا: مسح شامل أثناء
    // الدفع لا تُبعث بعده حالة مزامنة ولا تقدم مطبق. ما دُفع
    // خادميًا يبقى، والمزامنة التالية لحسابه تتقارب بأمان.
    credentials = await _revalidateCredentials(credentials);

    final now = _clock().toUtc();
    // حماية تعديل طارئ أثناء الجلب/الدفع: يُطبَّق المدمج دلتا
    // على المحلي الحالي لا دهسًا له — إضافات الدمج تُضاف وحذفه
    // يُحذف، وتعديلات المستخدم أثناء المزامنة تبقى فرقًا محليًا
    // عن القاعدة الجديدة للمزامنة التالية. (دهسٌ أو تركٌ كامل
    // كانا سيحوّلان مسحوبًا لم يُطبق إلى «حذف محلي» وهمي.)
    var localEditPreserved = false;
    try {
      final current = ProgressSnapshot.fromLocalState(await _local.load());
      localEditPreserved = current != local;
      final applied = _applyMergeDelta(
        snapshot: local,
        merged: merge.merged,
        current: current,
      );
      if (applied != current) {
        await _local.save(applied.toLocalState());
      }
      await _stateStore.save(
        ProgressSyncState(
          ownerId: credentials.userId,
          base: merge.merged,
          knownTombstones: merge.knownTombstonesAfter,
          lastSyncAt: now,
          observedPosition: _observedPosition,
          observedPositionAt: _observedPositionAt,
          extended: state?.extended,
        ),
      );
    } catch (_) {
      throw const ProgressSyncException(ProgressSyncErrorKind.localStorage);
    }

    // المرحلة الموسّعة بعد نجاح الأساسية وحفظ قاعدتها، وبفشل
    // مستقل معلن: غياب جداولها خادميًا أو تلف خطة محلية لا
    // يلغي مزامنة العلامات ولا يُخفى عن الواجهة.
    PlanStatsSyncOutcome? extendedOutcome;
    final ownerId = credentials.userId;
    final extendedRemote = _extendedRemote;
    final extendedLocal = _extendedLocal;
    if (extendedRemote != null && extendedLocal != null) {
      final result = await _syncExtended(
        credentials: credentials,
        remote: extendedRemote,
        localPort: extendedLocal,
        base: state?.extended ?? const ExtendedSyncBase(),
        now: now,
      );
      extendedOutcome = result.outcome;
      if (result.baseChanged) {
        try {
          // مسح شامل/خروج أثناء المرحلة الموسعة: لا تُبعث حالة
          // مزامنة حُذفت للتو بحفظ قاعدتها بعد المسح.
          credentials = await _revalidateCredentials(credentials);
          await _stateStore.save(
            ProgressSyncState(
              ownerId: ownerId,
              base: merge.merged,
              knownTombstones: merge.knownTombstonesAfter,
              lastSyncAt: now,
              observedPosition: _observedPosition,
              observedPositionAt: _observedPositionAt,
              extended: result.base,
            ),
          );
        } catch (error) {
          // الدفع والحفظ المحلي تمّا والقاعدة وحدها تأخرت؛
          // إعادة المحاولة تتقارب (اتحاد خطة وأكبر إحصاءات لا
          // يضاعفان). يُعلن فشل حفظ للجزأين الناجحين، أو سبب
          // فقدان الهوية نفسه إن كان هو ما منع الحفظ.
          final saveError = error is ProgressSyncException
              ? error.kind
              : ProgressSyncErrorKind.localStorage;
          extendedOutcome = PlanStatsSyncOutcome(
            planError: extendedOutcome.planError ?? saveError,
            statsError: extendedOutcome.statsError ?? saveError,
            planPushed: extendedOutcome.planPushed,
            planPulled: extendedOutcome.planPulled,
            planSettingsSource: extendedOutcome.planSettingsSource,
            statsRowsPushed: extendedOutcome.statsRowsPushed,
            statsRowsPulled: extendedOutcome.statsRowsPulled,
          );
        }
      }
    }

    return ProgressSyncOutcome(
      ownerId: ownerId,
      merge: merge,
      syncedAt: now,
      localEditPreserved: localEditPreserved,
      firstSync: state == null,
      extended: extendedOutcome,
    );
  }

  /// هوية الجلسة ما زالت صاحب المزامنة نفسه؟ يرجع اعتمادًا
  /// طازجًا له، ويرمي قبل أي دفع/تطبيق تالٍ إن خرج أو تبدّل.
  Future<ProgressSyncCredentials> _revalidateCredentials(
    ProgressSyncCredentials expected,
  ) async {
    final ProgressSyncCredentials? current;
    try {
      current = await _credentialsProvider();
    } catch (_) {
      throw const ProgressSyncException(ProgressSyncErrorKind.network);
    }
    if (current == null) {
      throw const ProgressSyncException(ProgressSyncErrorKind.notSignedIn);
    }
    if (current.userId != expected.userId) {
      throw const ProgressSyncException(ProgressSyncErrorKind.accountMismatch);
    }
    return current;
  }

  /// مرحلة الخطة/الإحصاءات: كل جزء جلب ← دمج ← دفع ← حفظ
  /// محلي، وخطؤه وحده. لا ترمي أبدًا؛ الأساسية نجحت قبلها.
  Future<
    ({PlanStatsSyncOutcome outcome, ExtendedSyncBase base, bool baseChanged})
  >
  _syncExtended({
    required ProgressSyncCredentials credentials,
    required PlanStatsSyncRemote remote,
    required LocalPlanStatsPort localPort,
    required ExtendedSyncBase base,
    required DateTime now,
  }) async {
    final LocalPlanStatsData localData;
    try {
      localData = await localPort.load();
    } catch (_) {
      return (
        outcome: const PlanStatsSyncOutcome(
          planError: ProgressSyncErrorKind.localStorage,
          statsError: ProgressSyncErrorKind.localStorage,
        ),
        base: base,
        baseChanged: false,
      );
    }

    var currentBase = base;
    var baseChanged = false;
    // اعتماد حي يُعاد التحقق منه قبل كل دفع وتطبيق محلي، كالمرحلة
    // الأساسية: خروج/تبدّل حساب/مسح شامل أثناء جلب الخطة أو
    // الإحصاءات يوقف الدفع والتطبيق قبل حدوثهما، فلا تُبعث خطة
    // أو إحصاءات بعد مسح ولا تُدفع في سياق حساب آخر. فقدان
    // الهوية في جزء يوقف الجزء التالي أيضًا بلا جلب زائد.
    var liveCredentials = credentials;
    ProgressSyncErrorKind? identityLost;
    Future<void> revalidateIdentity() async {
      try {
        liveCredentials = await _revalidateCredentials(liveCredentials);
      } on ProgressSyncException catch (e) {
        if (e.kind == ProgressSyncErrorKind.notSignedIn ||
            e.kind == ProgressSyncErrorKind.accountMismatch) {
          identityLost = e.kind;
        }
        rethrow;
      }
    }

    // --- جزء الخطة ---
    ProgressSyncErrorKind? planError;
    var planPushed = false;
    var planPulled = false;
    PlanSettingsSource? planSettingsSource;
    try {
      final localPlan = HifzPlanSyncSnapshot.fromLocalRaw(localData.planRaw);
      if (localData.planPresent && localPlan == null) {
        throw const ProgressSyncException(
          ProgressSyncErrorKind.localPlanInvalid,
        );
      }
      if (localPlan != null && localPlan.isTooLarge) {
        throw const ProgressSyncException(ProgressSyncErrorKind.planTooLarge);
      }
      var observedHash = currentBase.observedPlanHash;
      var observedAt = currentBase.observedPlanAt;
      if (observedAt != null && _isImplausiblyFuture(observedAt, now)) {
        // كرصد الموضع: طابع مستقبلي بعيد لا يحسم تعارض
        // إعدادات الخطة لصالح المحلي إلى الأبد.
        observedAt = now;
      }
      if (localPlan != null && observedHash != localPlan.observationHash) {
        observedHash = localPlan.observationHash;
        observedAt = now;
      }
      final remotePlan = await remote.fetchPlan(liveCredentials);
      final merge = mergeHifzPlan(
        base: currentBase.planSynced ? currentBase.planBase : null,
        local: localPlan,
        remote: remotePlan.snapshot,
        localChangedAt: localPlan == currentBase.planBase ? null : observedAt,
        remoteClientUpdatedAt: remotePlan.clientUpdatedAt,
      );
      final merged = merge.merged;
      if (merged != null && merged.isTooLarge) {
        throw const ProgressSyncException(ProgressSyncErrorKind.planTooLarge);
      }
      planSettingsSource = merge.settingsSource;
      final needsPush = merged != remotePlan.snapshot;
      planPulled = merged != localPlan;
      if (needsPush) {
        await revalidateIdentity();
        await remote.pushPlan(liveCredentials, merged);
        planPushed = true;
      }
      // حماية تعديل خطة أثناء الجلب/الدفع كالأساسية: المدمج
      // يُدمج فوق الحالي بقاعدة اللقطة، والقاعدة المحفوظة هي
      // ما على الخادم (merged) فيبقى التعديل فرقًا للمزامنة
      // التالية. إشارات AI المحلية تُعاد كما هي عند الكتابة.
      final LocalPlanStatsData currentData;
      try {
        currentData = await localPort.load();
      } catch (_) {
        throw const ProgressSyncException(ProgressSyncErrorKind.localStorage);
      }
      if (currentData.planRaw != localData.planRaw || planPulled) {
        await revalidateIdentity();
      }
      if (currentData.planRaw != localData.planRaw) {
        final currentPlan = HifzPlanSyncSnapshot.fromLocalRaw(
          currentData.planRaw,
        );
        if (currentData.planPresent && currentPlan == null) {
          throw const ProgressSyncException(
            ProgressSyncErrorKind.localPlanInvalid,
          );
        }
        final applied = mergeHifzPlan(
          base: localPlan,
          local: currentPlan,
          remote: merged,
          localChangedAt: now,
          remoteClientUpdatedAt: now,
        ).merged;
        try {
          await localPort.savePlanRaw(
            applied?.encodeForLocalWrite(currentData.planRaw),
          );
        } catch (_) {
          throw const ProgressSyncException(ProgressSyncErrorKind.localStorage);
        }
        observedHash = applied?.observationHash;
        observedAt = now;
      } else if (planPulled) {
        try {
          await localPort.savePlanRaw(
            merged?.encodeForLocalWrite(localData.planRaw),
          );
        } catch (_) {
          throw const ProgressSyncException(ProgressSyncErrorKind.localStorage);
        }
        observedHash = merged?.observationHash;
        observedAt = now;
      }
      final nextBase = currentBase.copyWith(
        planSynced: true,
        planBase: merged,
        clearPlanBase: merged == null,
        observedPlanHash: observedHash,
        clearObservedPlan: observedHash == null,
        observedPlanAt: observedAt,
      );
      if (nextBase != currentBase) baseChanged = true;
      currentBase = nextBase;
    } on ProgressSyncException catch (e) {
      planError = e.kind;
    } catch (_) {
      planError = ProgressSyncErrorKind.server;
    }

    // --- جزء الإحصاءات الآمنة ---
    ProgressSyncErrorKind? statsError;
    var statsRowsPushed = 0;
    var statsRowsPulled = 0;
    try {
      if (identityLost != null) {
        throw ProgressSyncException(identityLost!);
      }
      final aggregated = SafeStatsSnapshot.aggregate(
        localData.statsEntries,
        today: now,
      );
      final remoteStats = await remote.fetchStats(liveCredentials);
      final merge = mergeSafeStats(
        base: currentBase.statsBase,
        local: aggregated.snapshot,
        remote: remoteStats,
      );
      statsRowsPulled = merge.pulledRows;
      if (!merge.push.isEmpty) {
        await revalidateIdentity();
        await remote.pushStats(liveCredentials, merge.push);
        statsRowsPushed = merge.pushedRows;
      }
      // تعديل إحصاءات أثناء المزامنة يبقى فرقًا عن القاعدة
      // الجديدة بالدمج فوق الحالي، كالخطة والأساسية.
      final LocalPlanStatsData currentData;
      try {
        currentData = await localPort.load();
      } catch (_) {
        throw const ProgressSyncException(ProgressSyncErrorKind.localStorage);
      }
      final currentAggregated = SafeStatsSnapshot.aggregate(
        currentData.statsEntries,
        today: now,
      );
      final appliedStats = currentAggregated.snapshot == aggregated.snapshot
          ? merge.merged
          : mergeSafeStats(
              base: aggregated.snapshot,
              local: currentAggregated.snapshot,
              remote: merge.merged,
            ).merged;
      final nextEntries = [
        ...currentAggregated.preserved,
        for (final day in appliedStats.sortedDays) day.toStatsEvent(),
      ];
      final unchanged =
          jsonEncode([for (final e in currentData.statsEntries) e.toJson()]) ==
          jsonEncode([for (final e in nextEntries) e.toJson()]);
      if (!unchanged) {
        await revalidateIdentity();
        try {
          await localPort.saveStatsEntries(nextEntries);
        } catch (_) {
          throw const ProgressSyncException(ProgressSyncErrorKind.localStorage);
        }
      }
      final nextBase = currentBase.copyWith(statsBase: merge.merged);
      if (nextBase != currentBase) baseChanged = true;
      currentBase = nextBase;
    } on ProgressSyncException catch (e) {
      statsError = e.kind;
    } catch (_) {
      statsError = ProgressSyncErrorKind.server;
    }

    return (
      outcome: PlanStatsSyncOutcome(
        planError: planError,
        statsError: statsError,
        planPushed: planPushed,
        planPulled: planPulled,
        planSettingsSource: planSettingsSource,
        statsRowsPushed: statsRowsPushed,
        statsRowsPulled: statsRowsPulled,
      ),
      base: currentBase,
      baseChanged: baseChanged,
    );
  }

  /// دلتا الدمج على محلي تغيّر أثناء المزامنة: علامات أضافها
  /// الدمج عن اللقطة تُضاف، وعلامات حذفها الدمج عن اللقطة
  /// تُحذف، وما عداه من تعديلات المستخدم يبقى. الموضع: إن لم
  /// يغيّره المستخدم أثناء المزامنة أخذ المدمج، وإلا بقي موضعه.
  static ProgressSnapshot _applyMergeDelta({
    required ProgressSnapshot snapshot,
    required ProgressSnapshot merged,
    required ProgressSnapshot current,
  }) {
    Set<AyahPosition> applySet(
      Set<AyahPosition> snap,
      Set<AyahPosition> mergedSet,
      Set<AyahPosition> currentSet,
    ) =>
        {...currentSet, ...mergedSet.difference(snap)}
          ..removeAll(snap.difference(mergedSet));
    return ProgressSnapshot(
      memorized: applySet(
        snapshot.memorized,
        merged.memorized,
        current.memorized,
      ),
      bookmarks: applySet(
        snapshot.bookmarks,
        merged.bookmarks,
        current.bookmarks,
      ),
      lastPosition: current.lastPosition == snapshot.lastPosition
          ? merged.lastPosition
          : current.lastPosition,
    );
  }

  /// وقت تغيير الموضع المحلي تقديرًا: أول رصد للقيمة الحالية.
  /// القيمة المطابقة للقاعدة لا تحتاج وقتًا (لم تتغير محليًا).
  DateTime? _noteObservedPosition(
    ProgressSnapshot local,
    ProgressSyncState? state,
  ) {
    if (!_hasObserved) {
      _hasObserved = true;
      _observedPosition = state?.observedPosition;
      _observedPositionAt = state?.observedPositionAt;
    }
    if (_observedPosition != local.lastPosition) {
      _observedPosition = local.lastPosition;
      _observedPositionAt = _clock().toUtc();
    } else {
      // رصد محفوظ بطابع مستقبلي بعيد (ساعة كانت متقدمة ثم
      // صُححت): إعادة تثبيته الآن حتى لا يفوز الموضع المحلي
      // على كل تعديل جهاز آخر حقيقي حتى يبلغه الزمن.
      final observedAt = _observedPositionAt;
      final now = _clock().toUtc();
      if (observedAt != null && _isImplausiblyFuture(observedAt, now)) {
        _observedPositionAt = now;
      }
    }
    return _observedPositionAt;
  }
}

enum ProgressSyncStatus { idle, syncing, succeeded, failed }

/// متحكم الواجهة: حالة وآخر نتيجة/خطأ مصنّف، بلا أي محتوى
/// تقدم. الربط في progress_sync_page.dart زر صريح فقط؛ لا شيء
/// هنا يبدأ مزامنة من تلقاء نفسه.
class ProgressSyncController extends ChangeNotifier {
  ProgressSyncController(this._engine);

  /// ربط إنتاجي بحساب التطبيق الحي نفسه (لا نسخة ثانية: تحديث
  /// توكن التحديث الدوّار من متحكمين يبطل أحدهما الآخر) وبحالة
  /// محلية حية وإعداد بناء Supabase نفسه لطبقة الحساب.
  factory ProgressSyncController.withAccount({
    required AccountController account,
    required SupabaseAuthConfig config,
    http.Client? httpClient,
  }) {
    final remote = SupabaseProgressSyncRemote(
      config: config,
      httpClient: httpClient,
    );
    return ProgressSyncController(
      ProgressSyncEngine(
        remote: remote,
        // المرحلة الموسّعة بالمحوّل نفسه وبمفاتيح الخطة/سجل
        // النشاط القائمة؛ غياب جداولها خادميًا يفشل جزؤها وحده
        // معلنًا ولا يكسر الأساسية (انظر _syncExtended).
        extendedRemote: remote,
        extendedLocal: SharedPrefsLocalPlanStatsPort(),
        local: ControllerLocalProgressPort(LocalStateController.instance),
        stateStore: SharedPrefsProgressSyncStateStore(),
        credentialsProvider: () async {
          final session = await account.validSession();
          if (session == null) return null;
          return ProgressSyncCredentials(
            userId: session.user.id,
            accessToken: session.accessToken,
          );
        },
      ),
    );
  }

  final ProgressSyncEngine _engine;

  ProgressSyncStatus _status = ProgressSyncStatus.idle;
  ProgressSyncOutcome? _lastOutcome;
  ProgressSyncErrorKind? _lastError;
  DateTime? _lastSyncAt;
  bool _disposed = false;

  /// جيل العرض: مسح لتبدّل حساب أو مزامنة أحدث يبطل نشر نتيجة
  /// عملية سابقة ما زالت جارية عند اكتمالها.
  int _generation = 0;

  ProgressSyncStatus get status => _status;
  ProgressSyncOutcome? get lastOutcome => _lastOutcome;
  ProgressSyncErrorKind? get lastError => _lastError;
  DateTime? get lastSyncAt => _lastSyncAt;
  bool get isSyncing => _status == ProgressSyncStatus.syncing;

  /// قراءة آخر وقت مزامنة محفوظ بلا شبكة (لعرض الحالة عند فتح
  /// القسم). تلف الحالة يظهر خطأً مصنّفًا لا انهيارًا.
  ///
  /// [expectedOwnerId] هو حساب الجلسة الحالية: بلا حساب لا
  /// يُعرض وقت آخر مزامنة أصلًا، وحالة مربوطة بحساب آخر تظهر
  /// اختلاف حساب دون كشف وقتها أو نتيجتها للحساب الحالي.
  Future<void> refreshStatus({String? expectedOwnerId}) async {
    if (isSyncing) return;
    final generation = ++_generation;
    final ProgressSyncStateLoad loaded;
    try {
      loaded = await _engine.loadState();
    } catch (_) {
      if (generation != _generation) return;
      _lastSyncAt = null;
      _lastOutcome = null;
      _lastError = ProgressSyncErrorKind.localStorage;
      _status = ProgressSyncStatus.failed;
      _notify();
      return;
    }
    if (generation != _generation) return;
    switch (loaded) {
      case ProgressSyncStatePresent(:final state):
        if (expectedOwnerId == null) {
          _lastSyncAt = null;
          _lastOutcome = null;
          if (_status == ProgressSyncStatus.succeeded) {
            _status = ProgressSyncStatus.idle;
          }
        } else if (state.ownerId != expectedOwnerId) {
          _lastSyncAt = null;
          _lastOutcome = null;
          _lastError = ProgressSyncErrorKind.accountMismatch;
          _status = ProgressSyncStatus.failed;
        } else {
          _lastSyncAt = state.lastSyncAt;
          if (_lastOutcome?.ownerId != expectedOwnerId) {
            _lastOutcome = null;
            if (_status == ProgressSyncStatus.succeeded) {
              _status = ProgressSyncStatus.idle;
            }
          }
          if (_status == ProgressSyncStatus.failed &&
              (_lastError == ProgressSyncErrorKind.accountMismatch ||
                  _lastError == ProgressSyncErrorKind.localSyncStateInvalid)) {
            _lastError = null;
            _status = ProgressSyncStatus.idle;
          }
        }
      case ProgressSyncStateAbsent():
        _lastSyncAt = null;
        if (_lastOutcome?.ownerId != expectedOwnerId) {
          _lastOutcome = null;
          if (_status == ProgressSyncStatus.succeeded) {
            _status = ProgressSyncStatus.idle;
          }
        }
        if (_status == ProgressSyncStatus.failed &&
            (_lastError == ProgressSyncErrorKind.accountMismatch ||
                _lastError == ProgressSyncErrorKind.localSyncStateInvalid)) {
          _lastError = null;
          _status = ProgressSyncStatus.idle;
        }
      case ProgressSyncStateInvalid():
        _lastSyncAt = null;
        _lastOutcome = null;
        _lastError = ProgressSyncErrorKind.localSyncStateInvalid;
        _status = ProgressSyncStatus.failed;
    }
    _notify();
  }

  /// مسح حالة العرض العابرة عند تبدّل الحساب على الجهاز نفسه،
  /// حتى لا يرى حساب جديد نجاح/فشل/وقت حساب سابق. لا يمس حالة
  /// المزامنة المحفوظة ولا التقدم المحلي، ولا يعمل أثناء مزامنة
  /// جارية (الواجهة تمنع الخروج/التبديل أثناءها أصلًا).
  void clearTransientStatus() {
    // حتى أثناء مزامنة جارية: نتيجتها لن تُنشر بعد المسح
    // (جيل العرض)، وإن اكتملت خادميًا لحسابها الأصلي.
    _generation++;
    if (isSyncing) {
      _lastOutcome = null;
      _lastError = null;
      _lastSyncAt = null;
      _notify();
      return;
    }
    _lastOutcome = null;
    _lastError = null;
    _lastSyncAt = null;
    _status = ProgressSyncStatus.idle;
    _notify();
  }

  Future<bool> syncNow() async {
    if (isSyncing) return false;
    final generation = ++_generation;
    _status = ProgressSyncStatus.syncing;
    _lastError = null;
    _notify();
    try {
      final outcome = await _engine.syncNow();
      if (generation != _generation) {
        // مُسح العرض لتبدّل حساب أثناء المزامنة: لا نتيجة ولا
        // وقت لحساب سابق في جلسة التالي.
        _status = ProgressSyncStatus.idle;
        _notify();
        return false;
      }
      _lastOutcome = outcome;
      _lastSyncAt = outcome.syncedAt;
      _status = ProgressSyncStatus.succeeded;
      _notify();
      return true;
    } on ProgressSyncException catch (e) {
      if (generation != _generation) {
        _status = ProgressSyncStatus.idle;
        _notify();
        return false;
      }
      _lastError = e.kind;
      _status = ProgressSyncStatus.failed;
      _notify();
      return false;
    } catch (_) {
      if (generation != _generation) {
        _status = ProgressSyncStatus.idle;
        _notify();
        return false;
      }
      // المحرك يصنّف كل فشل متوقع؛ أي استثناء آخر غير متوقع
      // يظهر خطأ خادم عامًا آمنًا بدل بقاء الواجهة «جارٍ» للأبد
      // أو تسريب تفاصيل داخلية.
      _lastError = ProgressSyncErrorKind.server;
      _status = ProgressSyncStatus.failed;
      _notify();
      return false;
    }
  }

  /// تمرير رصد موضع محلي للمحرك (انظر
  /// [ProgressSyncEngine.observeLocalPosition]).
  void observeLocalPosition(AyahPosition? position) =>
      _engine.observeLocalPosition(position);

  Future<void> resetSyncState() async {
    if (isSyncing) return;
    final generation = ++_generation;
    try {
      await _engine.resetSyncState();
    } catch (_) {
      if (generation != _generation) return;
      _lastError = ProgressSyncErrorKind.localStorage;
      _status = ProgressSyncStatus.failed;
      _notify();
      return;
    }
    if (generation != _generation) return;
    _lastSyncAt = null;
    _lastOutcome = null;
    _lastError = null;
    _status = ProgressSyncStatus.idle;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// محوّل PostgREST لجداول المخطط، بحزمة `http` الموجودة أصلًا
/// وبلا حزمة Supabase، على نمط عميل Auth القائم. كل رد يُتحقق
/// منه صارمًا قبل أن يراه المحرك: مالك مختلف أو نوع/كيان غير
/// معروف أو موضع مستحيل أو تكرار أو حجم مفرط = رفض كامل.
///
/// ترقيم الصفحات إلزامي: PostgREST يقطع الرد عند حد افتراضي
/// (1000 صف غالبًا) بصمت، وقطع صامت هنا يعني حذف تقدم عند
/// الدمج؛ لذا limit/offset بترتيب ثابت حتى صفحة ناقصة، بسقف
/// كلي يساوي أقصى علامات ممكنة (6236×2).
class SupabaseProgressSyncRemote
    implements ProgressSyncRemote, PlanStatsSyncRemote {
  SupabaseProgressSyncRemote({
    required this.config,
    this._httpClient,
    this.timeout = const Duration(seconds: 20),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final SupabaseAuthConfig config;
  final Duration timeout;
  final http.Client? _httpClient;
  final DateTime Function() _clock;

  static const int _pageSize = 1000;
  static const int _maxMarkRows = LocalState.totalAyahs * 2;
  // يتسع لخطة بحدّها المعلن (٤MB) وغلاف صفها، لا أكثر.
  static const int _maxResponseBytes = 6 * 1024 * 1024;
  static const int _upsertChunk = 500;
  static const int _deleteChunk = 100;

  @override
  bool get isConfigured => config.isConfigured;

  Uri _endpoint(String table, [Map<String, String>? query]) =>
      config.baseUri!.replace(path: '/rest/v1/$table', queryParameters: query);

  Map<String, String> _headers(
    ProgressSyncCredentials credentials, {
    String? prefer,
  }) => {
    'apikey': config.anonKey.trim(),
    'Authorization': 'Bearer ${credentials.accessToken}',
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    'Prefer': ?prefer,
  };

  void _requireConfigured() {
    if (!isConfigured) {
      throw const ProgressSyncException(ProgressSyncErrorKind.notConfigured);
    }
  }

  @override
  Future<RemoteProgress> fetch(ProgressSyncCredentials credentials) async {
    _requireConfigured();
    final markRows = await _fetchAllPages(
      'ayah_marks',
      credentials,
      select: 'owner_id,surah,ayah,kind,client_updated_at,updated_at',
      order: 'surah.asc,ayah.asc,kind.asc',
      maxRows: _maxMarkRows,
    );
    final marks = <ProgressMark>{};
    final markUpdatedAt = <ProgressMark, DateTime>{};
    for (final row in markRows) {
      _requireOwner(row, credentials);
      final surah = row['surah'];
      final ayah = row['ayah'];
      final kind = ProgressMarkKind.fromWireName(row['kind']);
      if (surah is! int || ayah is! int || kind == null) {
        throw const ProgressSyncException(
          ProgressSyncErrorKind.invalidServerData,
        );
      }
      if (!AyahPosition.isValid(surah, ayah)) {
        throw const ProgressSyncException(
          ProgressSyncErrorKind.invalidServerData,
        );
      }
      final updatedAt = _parseTimestamp(row['updated_at']);
      if (updatedAt == null) {
        throw const ProgressSyncException(
          ProgressSyncErrorKind.invalidServerData,
        );
      }
      if (row['client_updated_at'] != null &&
          _parseTimestamp(row['client_updated_at']) == null) {
        throw const ProgressSyncException(
          ProgressSyncErrorKind.invalidServerData,
        );
      }
      final mark = ProgressMark(
        position: AyahPosition(surah: surah, ayah: ayah),
        kind: kind,
      );
      if (!marks.add(mark)) {
        throw const ProgressSyncException(
          ProgressSyncErrorKind.invalidServerData,
        );
      }
      markUpdatedAt[mark] = updatedAt;
    }

    final tombstoneRows = await _fetchAllPages(
      'sync_tombstones',
      credentials,
      select: 'owner_id,entity,entity_key,deleted_at',
      order: 'entity_key.asc',
      maxRows: _maxMarkRows,
    );
    final tombstones = <ProgressMark, DateTime>{};
    for (final row in tombstoneRows) {
      _requireOwner(row, credentials);
      // كيان غير معروف = إصدار مستقبلي لا نفهمه: رفض لا تجاهل،
      // لأن تجاهل شاهد حذف قد يبعث محذوفًا.
      if (row['entity'] != 'ayah_mark') {
        throw const ProgressSyncException(
          ProgressSyncErrorKind.invalidServerData,
        );
      }
      final key = row['entity_key'];
      final mark = key is String ? ProgressMark.fromEntityKey(key) : null;
      final deletedAt = _parseTimestamp(row['deleted_at']);
      if (mark == null || deletedAt == null) {
        throw const ProgressSyncException(
          ProgressSyncErrorKind.invalidServerData,
        );
      }
      if (tombstones.containsKey(mark)) {
        throw const ProgressSyncException(
          ProgressSyncErrorKind.invalidServerData,
        );
      }
      tombstones[mark] = deletedAt;
    }

    final readingRows = await _getJsonList(
      _endpoint('reading_state', {
        'select': 'owner_id,last_surah,last_ayah,client_updated_at',
        'owner_id': 'eq.${credentials.userId}',
      }),
      credentials,
    );
    if (readingRows.length > 1) {
      throw const ProgressSyncException(
        ProgressSyncErrorKind.invalidServerData,
      );
    }
    AyahPosition? lastPosition;
    DateTime? lastPositionAt;
    if (readingRows.isNotEmpty) {
      final row = readingRows.single;
      _requireOwner(row, credentials);
      final surah = row['last_surah'];
      final ayah = row['last_ayah'];
      if (surah == null && ayah == null) {
        lastPosition = null;
      } else if (surah is int &&
          ayah is int &&
          AyahPosition.isValid(surah, ayah)) {
        lastPosition = AyahPosition(surah: surah, ayah: ayah);
      } else {
        throw const ProgressSyncException(
          ProgressSyncErrorKind.invalidServerData,
        );
      }
      lastPositionAt = _clientTimestamp(row['client_updated_at']);
    }

    return RemoteProgress(
      marks: marks,
      markServerUpdatedAt: markUpdatedAt,
      tombstones: tombstones,
      hasReadingStateRow: readingRows.isNotEmpty,
      lastPosition: lastPosition,
      lastPositionClientUpdatedAt: lastPositionAt,
    );
  }

  @override
  Future<void> push(
    ProgressSyncCredentials credentials,
    ProgressPush push,
  ) async {
    _requireConfigured();
    final nowIso = _clock().toUtc().toIso8601String();

    // الترتيب: إثبات الحاضر أولًا ثم حذف الغائب، حتى لا توجد
    // لحظة يرى فيها جهاز آخر فراغًا مضللًا. كل خطوة idempotent.
    for (final chunk in _chunks(_sortedMarks(push.upsertMarks), _upsertChunk)) {
      await _send(
        credentials,
        (client) => client.post(
          _endpoint('ayah_marks'),
          headers: _headers(
            credentials,
            prefer: 'resolution=merge-duplicates,return=minimal',
          ),
          body: jsonEncode([
            for (final mark in chunk)
              {
                'owner_id': credentials.userId,
                'surah': mark.position.surah,
                'ayah': mark.position.ayah,
                'kind': mark.kind.wireName,
                'client_updated_at': nowIso,
              },
          ]),
        ),
      );
    }
    for (final chunk in _chunks(
      _sortedMarks(push.deleteTombstones),
      _deleteChunk,
    )) {
      await _send(
        credentials,
        (client) => client.delete(
          _endpoint('sync_tombstones', {
            'owner_id': 'eq.${credentials.userId}',
            'entity': 'eq.ayah_mark',
            'entity_key':
                'in.(${chunk.map((m) => '"${m.entityKey}"').join(',')})',
          }),
          headers: _headers(credentials, prefer: 'return=minimal'),
        ),
      );
    }
    for (final chunk in _chunks(_sortedMarks(push.deleteMarks), _deleteChunk)) {
      await _send(
        credentials,
        (client) => client.delete(
          _endpoint('ayah_marks', {
            'owner_id': 'eq.${credentials.userId}',
            'or':
                '(${chunk.map((m) => 'and(surah.eq.${m.position.surah},ayah.eq.${m.position.ayah},kind.eq.${m.kind.wireName})').join(',')})',
          }),
          headers: _headers(credentials, prefer: 'return=minimal'),
        ),
      );
    }
    for (final chunk in _chunks(
      _sortedMarks(push.upsertTombstones),
      _upsertChunk,
    )) {
      await _send(
        credentials,
        (client) => client.post(
          _endpoint('sync_tombstones'),
          headers: _headers(
            credentials,
            prefer: 'resolution=merge-duplicates,return=minimal',
          ),
          body: jsonEncode([
            for (final mark in chunk)
              {
                'owner_id': credentials.userId,
                'entity': 'ayah_mark',
                'entity_key': mark.entityKey,
              },
          ]),
        ),
      );
    }
    if (push.pushReadingState) {
      await _send(
        credentials,
        (client) => client.post(
          _endpoint('reading_state'),
          headers: _headers(
            credentials,
            prefer: 'resolution=merge-duplicates,return=minimal',
          ),
          body: jsonEncode({
            'owner_id': credentials.userId,
            'last_surah': push.lastPosition?.surah,
            'last_ayah': push.lastPosition?.ayah,
            'client_updated_at': nowIso,
          }),
        ),
      );
    }
  }

  @override
  Future<RemotePlan> fetchPlan(ProgressSyncCredentials credentials) async {
    _requireConfigured();
    final rows = await _getJsonList(
      _endpoint('hifz_plan_state', {
        'select': 'owner_id,plan,client_updated_at',
        'owner_id': 'eq.${credentials.userId}',
      }),
      credentials,
      extendedTable: true,
    );
    if (rows.length > 1) {
      throw const ProgressSyncException(
        ProgressSyncErrorKind.invalidServerData,
      );
    }
    if (rows.isEmpty) return RemotePlan.absent;
    final row = rows.single;
    _requireOwner(row, credentials);
    // خطة خادمية تُفك بنفس صرامة المحلية: مفتاح مجهول أو
    // إشارات AI فيها (لا يجب أن توجد أصلًا) أو حجم مفرط =
    // رفض كامل لجزء الخطة، والمحلي لا يُمسّ.
    final snapshot = HifzPlanSyncSnapshot.fromJson(row['plan']);
    if (snapshot == null || snapshot.isTooLarge) {
      throw const ProgressSyncException(
        ProgressSyncErrorKind.invalidServerData,
      );
    }
    final clientUpdatedAt = _clientTimestamp(row['client_updated_at']);
    return RemotePlan(
      hasRow: true,
      snapshot: snapshot,
      clientUpdatedAt: clientUpdatedAt,
    );
  }

  @override
  Future<void> pushPlan(
    ProgressSyncCredentials credentials,
    HifzPlanSyncSnapshot? snapshot,
  ) async {
    _requireConfigured();
    if (snapshot == null) {
      await _send(
        credentials,
        (client) => client.delete(
          _endpoint('hifz_plan_state', {
            'owner_id': 'eq.${credentials.userId}',
          }),
          headers: _headers(credentials, prefer: 'return=minimal'),
        ),
        extendedTable: true,
      );
      return;
    }
    await _send(
      credentials,
      (client) => client.post(
        _endpoint('hifz_plan_state'),
        headers: _headers(
          credentials,
          prefer: 'resolution=merge-duplicates,return=minimal',
        ),
        body: jsonEncode({
          'owner_id': credentials.userId,
          'plan': snapshot.toJson(),
          'client_updated_at': _clock().toUtc().toIso8601String(),
        }),
      ),
      extendedTable: true,
    );
  }

  @override
  Future<SafeStatsSnapshot> fetchStats(
    ProgressSyncCredentials credentials,
  ) async {
    _requireConfigured();
    final rows = await _fetchAllPages(
      'stats_daily',
      credentials,
      select: 'owner_id,day,kind,ayahs,event_count,minutes',
      order: 'day.asc,kind.asc',
      maxRows: kSafeStatsMaxRows,
      extendedTable: true,
    );
    final days = <SafeStatsDay>[];
    final seen = <String>{};
    for (final row in rows) {
      _requireOwner(row, credentials);
      final day = SafeStatsDay.fromJsonStrict({
        'date': row['day'],
        'kind': row['kind'],
        'ayahs': row['ayahs'],
        'count': row['event_count'],
        'minutes': row['minutes'],
      });
      if (day == null || day.isZero || !seen.add(day.key)) {
        throw const ProgressSyncException(
          ProgressSyncErrorKind.invalidServerData,
        );
      }
      days.add(day);
    }
    return SafeStatsSnapshot(days);
  }

  @override
  Future<void> pushStats(
    ProgressSyncCredentials credentials,
    SafeStatsPush push,
  ) async {
    _requireConfigured();
    final nowIso = _clock().toUtc().toIso8601String();
    final sortedUpserts = [...push.upsertDays]
      ..sort((a, b) => a.key.compareTo(b.key));
    for (var i = 0; i < sortedUpserts.length; i += _upsertChunk) {
      final chunk = sortedUpserts.sublist(
        i,
        i + _upsertChunk > sortedUpserts.length
            ? sortedUpserts.length
            : i + _upsertChunk,
      );
      await _send(
        credentials,
        (client) => client.post(
          _endpoint('stats_daily'),
          headers: _headers(
            credentials,
            prefer: 'resolution=merge-duplicates,return=minimal',
          ),
          body: jsonEncode([
            for (final day in chunk)
              {
                'owner_id': credentials.userId,
                'day': day.toJson()['date'],
                'kind': day.kind.name,
                'ayahs': day.ayahs,
                'event_count': day.count,
                'minutes': day.minutes,
                'client_updated_at': nowIso,
              },
          ]),
        ),
        extendedTable: true,
      );
    }
    final sortedDeletes = push.deleteKeys.toList()..sort();
    for (var i = 0; i < sortedDeletes.length; i += _deleteChunk) {
      final chunk = sortedDeletes.sublist(
        i,
        i + _deleteChunk > sortedDeletes.length
            ? sortedDeletes.length
            : i + _deleteChunk,
      );
      await _send(
        credentials,
        (client) => client.delete(
          _endpoint('stats_daily', {
            'owner_id': 'eq.${credentials.userId}',
            'or':
                '(${chunk.map((key) {
                  final split = key.lastIndexOf(':');
                  return 'and(day.eq.${key.substring(0, split)},kind.eq.${key.substring(split + 1)})';
                }).join(',')})',
          }),
          headers: _headers(credentials, prefer: 'return=minimal'),
        ),
        extendedTable: true,
      );
    }
  }

  void _requireOwner(
    Map<String, dynamic> row,
    ProgressSyncCredentials credentials,
  ) {
    // RLS يحصر الصفوف بصاحبها خادميًا؛ هذا تحقق دفاعي إضافي:
    // صف مالك آخر يعني خللًا خادميًا لا يُدمج في تقدم المستخدم.
    if (row['owner_id'] != credentials.userId) {
      throw const ProgressSyncException(
        ProgressSyncErrorKind.invalidServerData,
      );
    }
  }

  /// طابع كاتب خادمي لحسم تعارض: صالح الشكل لكنه مستقبلي
  /// بعيدًا عن ساعة هذا الجهاز يُرجع null (كغائب) بدل أن
  /// يسمّم حسم الموضع/الخطة؛ الشكل الفاسد يبقى رفضًا.
  DateTime? _clientTimestamp(Object? value) {
    if (value == null) return null;
    final parsed = _parseTimestamp(value);
    if (parsed == null) {
      throw const ProgressSyncException(
        ProgressSyncErrorKind.invalidServerData,
      );
    }
    return _isImplausiblyFuture(parsed, _clock()) ? null : parsed;
  }

  Future<List<Map<String, dynamic>>> _fetchAllPages(
    String table,
    ProgressSyncCredentials credentials, {
    required String select,
    required String order,
    required int maxRows,
    bool extendedTable = false,
  }) async {
    final rows = <Map<String, dynamic>>[];
    while (true) {
      final page = await _getJsonList(
        _endpoint(table, {
          'select': select,
          'owner_id': 'eq.${credentials.userId}',
          'order': order,
          'limit': '$_pageSize',
          'offset': '${rows.length}',
        }),
        credentials,
        extendedTable: extendedTable,
      );
      rows.addAll(page);
      if (rows.length > maxRows) {
        throw const ProgressSyncException(
          ProgressSyncErrorKind.invalidServerData,
        );
      }
      if (page.length < _pageSize) return rows;
    }
  }

  Future<List<Map<String, dynamic>>> _getJsonList(
    Uri uri,
    ProgressSyncCredentials credentials, {
    bool extendedTable = false,
  }) async {
    final response = await _send(
      credentials,
      (client) => client.get(uri, headers: _headers(credentials)),
      extendedTable: extendedTable,
    );
    Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } catch (_) {
      decoded = null;
    }
    if (decoded is! List) {
      throw const ProgressSyncException(
        ProgressSyncErrorKind.invalidServerData,
      );
    }
    final rows = <Map<String, dynamic>>[];
    for (final entry in decoded) {
      if (entry is! Map<String, dynamic>) {
        throw const ProgressSyncException(
          ProgressSyncErrorKind.invalidServerData,
        );
      }
      rows.add(entry);
    }
    return rows;
  }

  /// إرسال واحد بمهلة وتصنيف فشل؛ لا يُعاد نص الخادم الخام أبدًا.
  Future<http.Response> _send(
    ProgressSyncCredentials credentials,
    Future<http.Response> Function(http.Client client) run, {
    bool extendedTable = false,
  }) async {
    final http.Response response;
    try {
      final injected = _httpClient;
      if (injected != null) {
        response = await run(injected).timeout(timeout);
      } else {
        final client = http.Client();
        try {
          response = await run(client).timeout(timeout);
        } finally {
          client.close();
        }
      }
    } on TimeoutException {
      throw const ProgressSyncException(ProgressSyncErrorKind.network);
    } on http.ClientException {
      throw const ProgressSyncException(ProgressSyncErrorKind.network);
    } catch (e) {
      if (e is ProgressSyncException) rethrow;
      throw const ProgressSyncException(ProgressSyncErrorKind.network);
    }
    if (response.bodyBytes.length > _maxResponseBytes) {
      throw const ProgressSyncException(
        ProgressSyncErrorKind.invalidServerData,
      );
    }
    final status = response.statusCode;
    if (status >= 200 && status < 300) return response;
    // جدول موسّع غائب (هجرة غير مطبقة): PostgREST يرد 404
    // برمز مخطط معروف. يُصنّف تعذّرًا معلنًا للجزء وحده، ولا
    // يُسرَّب نص الخادم. غياب جدول أساسي يبقى خطأ خادم.
    if (extendedTable &&
        status == 404 &&
        (response.body.contains('PGRST205') ||
            response.body.contains('42P01'))) {
      throw const ProgressSyncException(
        ProgressSyncErrorKind.planStatsUnavailable,
      );
    }
    throw ProgressSyncException(switch (status) {
      401 || 403 => ProgressSyncErrorKind.unauthorized,
      429 => ProgressSyncErrorKind.rateLimited,
      _ => ProgressSyncErrorKind.server,
    });
  }

  static List<ProgressMark> _sortedMarks(Set<ProgressMark> marks) =>
      marks.toList()..sort((a, b) => a.entityKey.compareTo(b.entityKey));

  static Iterable<List<ProgressMark>> _chunks(
    List<ProgressMark> marks,
    int size,
  ) sync* {
    for (var i = 0; i < marks.length; i += size) {
      yield marks.sublist(i, i + size > marks.length ? marks.length : i + size);
    }
  }
}
