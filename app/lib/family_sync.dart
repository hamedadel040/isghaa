// SPDX-License-Identifier: AGPL-3.0-or-later
/// مزامنة العائلة الخادمية (عميل فقط) — طبقة فوق مخطط Supabase
/// في `supabase/` (جداول `families` و`family_members` و
/// `member_progress` و`family_invites`، وموافقة مشاركة تقدم
/// الطفل في migration 5 غير المطبقة حيًا بعد).
///
/// قواعد ثابتة لهذه الطبقة:
/// - الضيف/المحلي كامل دائمًا، وعائلة الجهاز المحلية
///   (`family.dart`) لا تُرفع أبدًا تلقائيًا ولا ضمنيًا: العائلة
///   الخادمية مساحة مستقلة، وكل فعل فيها صريح بضغطة مستخدم
///   (تحميل، إنشاء، دعوة، قبول، موافقة، دفع ملخص، حذف). لا
///   شبكة في الخلفية ولا عند فتح القسم.
/// - لا مشاركة لتقدم طفل بلا موافقة ولي أمر صريحة مسجلة:
///   طفل يديره ولي الأمر يوافق عنه وليٌّ في العائلة (ولا موافقة
///   إن كان عمره المذكور بالغًا)، وطفل مرتبط بحساب يوافق بنفسه
///   فقط — ولي الأمر متلقي الملخص لا يوافق نيابة عنه — ومع عمر
///   مذكور دون ١٨ يلزم تأكيد ولي أمر إضافي بعد منحه. العميل
///   يرفض الدفع قبل الشبكة إن لم تكن الموافقة نشطة، والخادم
///   يفرضها بـtrigger (migration 5) حتى لو تجاوز عميلٌ الواجهة.
///   إن غابت جداول/دوال الموافقة خادميًا (migration 5 غير
///   مطبقة) تُعلن مشاركة تقدم الأطفال غير مفعّلة ويرفض العميل
///   الدفع مغلقًا، بينما إدارة العائلة والدعوات تعمل.
/// - الإلغاء أسهل من المنح: صاحب المقعد أو أي ولي أمر يلغي
///   الموافقة في أي وقت، وإلغاؤها يمسح الملخص المشارك خادميًا
///   في المعاملة نفسها. حذف الملخص وحده وحذف العضو/العائلة
///   والمغادرة أفعال صريحة منفصلة.
/// - ما يُشارك ملخص فقط: آيات محفوظة وهدف ورد ومنجزه ونقاط.
///   علامات الآيات التفصيلية (`ayah_marks`) لصاحب الحساب وحده
///   حتى عن ولي الأمر، ولا صوت ولا ملحوظات أخطاء ولا موقع.
/// - الدعوات: كود عالي العشوائية (٢٥٦ بت) يولّده جهاز ولي
///   الأمر، لا يُخزَّن خادميًا إلا هاشه ولا يُحفظ على الجهاز
///   ولا يُطبع؛ يُعرض مرة واحدة. العميل ينشئ دعوات أحادية
///   الاستخدام فقط رغم سماح المخطط بأكثر. قبول الدعوة انضمام
///   فقط، لا موافقة على مشاركة تقدم.
/// - لا أسرار: توكن الوصول في ترويسة Authorization وحدها ولا
///   يُطبع ولا يُحفظ هنا؛ كود الدعوة لا يدخل أي سجل أو خطأ.
///   بيانات خادم مشوّهة/دور مجهول/حجم مفرط تُرفض كاملة قبل
///   العرض، وأسماء الخادم تُنقّى من محارف التحكم بالاتجاه حتى
///   لا تُنتحل واجهةً.
/// - لقطة حساب سابق لا تظهر لحساب آخر على الجهاز نفسه: تبدّل
///   الحساب يمسح اللقطة والخطأ قبل أي عرض أو فعل.
///
/// حدّ صريح: لم تُختبر هذه الطبقة ضد Supabase حي، وmigration 5
/// (الموافقة) غير مطبقة على المشروع الحي بعد؛ الاختبارات وهمية
/// بالكامل (منفذ بعيد وHTTP محقونان). لا ادعاء جاهزية إنتاجية
/// قبل تطبيق migration 5 واختبار RLS بمستخدمين حقيقيين ومراجعة
/// قانونية لبيانات الأطفال (docs/family-sync.md).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'account_auth.dart';
import 'family.dart';
import 'kids.dart' show sha256Hex;
import 'progress_sync.dart' show ProgressSyncCredentials;

/// إصدار نص الموافقة المعروض في الواجهة؛ يُسجَّل خادميًا مع كل
/// منح. رفع الإصدار قرار منتج/قانوني صريح: لا يبطل وحده
/// موافقات سابقة (انظر migration 5).
const int kFamilyConsentVersion = 1;

/// نطاق الموافقة الوحيد حاليًا، مطابق لقيد الخادم.
const String kFamilyConsentScope = 'progress_summary';

/// حدود العميل المطابقة لقيود المخطط (دفاع قبل الشبكة؛ الخادم
/// هو الفرض النهائي).
const int kFamilyNameMaxLength = 60;
const int kFamilyMemberNameMaxLength = 40;
const int kFamilyMaxMembersPerFamily = 50;
const int kFamilyMaxGuardianFamilies = 10;

/// سقف مقاعد الحساب المرتبطة كلها (وليًا وطفلًا) خادميًا
/// (migration 11): قبله كان قبول الدعوات بلا سقف، فتتجاوز
/// المقاعد سقف جلب اللقطة وتتعطل إدارة العائلة كلها.
const int kFamilyMaxLinkedSeats = 50;

/// أعمار المقاعد: اختياري، ١..١٢٠، بلا تاريخ ميلاد أبدًا.
const int kFamilyMinAgeYears = 1;
const int kFamilyMaxAgeYears = 120;
const int kFamilyAdultAgeYears = 18;

/// محارف تحكم/اتجاه لا تدخل اسمًا يُعرض: تُرفض في إدخال
/// المستخدم وتُجرَّد من أسماء الخادم قبل العرض، حتى لا ينتحل
/// اسمُ عضوٍ واجهةَ التطبيق أو يخفي نصًا.
bool _isBidiOrControl(int rune) =>
    rune < 0x20 ||
    rune == 0x7f ||
    rune == 0x61c ||
    (rune >= 0x202a && rune <= 0x202e) ||
    (rune >= 0x2066 && rune <= 0x2069) ||
    rune == 0x200e ||
    rune == 0x200f ||
    rune == 0xfeff;

/// تنقية اسم قادم من الخادم للعرض: تجريد محارف التحكم بالاتجاه
/// وقصّ الطول. الاسم الفارغ بعد التنقية يعني بيانات مشوّهة.
/// القصّ بالرونات لا بوحدات UTF-16: قصّ substring قد يشطر زوج
/// بديل (إيموجي) فيترك نصفًا وحيدًا في العرض، وحدّ الخادم
/// char_length يعدّ الأحرف لا الوحدات.
String sanitizeServerName(String raw, {required int maxLength}) {
  final runes = raw.runes.where((r) => !_isBidiOrControl(r)).toList();
  final cleaned = String.fromCharCodes(runes).trim();
  if (cleaned.runes.length <= maxLength) return cleaned;
  return String.fromCharCodes(cleaned.runes.take(maxLength)).trim();
}

/// تحقق اسم يُدخله المستخدم قبل الشبكة؛ يرجع الاسم المقصوص أو
/// null إن كان فارغًا/طويلًا/فيه محارف تحكم بالاتجاه. الطول
/// بالرونات مطابقةً لـchar_length خادميًا، فاسم إيموجي ضمن الحد
/// لا يُرفض محليًا لكون وحداته ضعف أحرفه.
String? validateFamilyInputName(String raw, {required int maxLength}) {
  if (raw.runes.any(_isBidiOrControl)) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.runes.length > maxLength) return null;
  return trimmed;
}

bool isValidFamilyAge(int? ageYears) =>
    ageYears == null ||
    (ageYears >= kFamilyMinAgeYears && ageYears <= kFamilyMaxAgeYears);

/// عائلة خادمية كما يراها صاحب الحساب (عضو فيها حتمًا).
class ServerFamily {
  const ServerFamily({
    required this.id,
    required this.name,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;

  /// معرّف حساب المنشئ أو null إن حذف حسابه؛ لا يُعرض.
  final String? createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  @override
  String toString() => 'ServerFamily(name: $name)';
}

/// مقعد في عائلة خادمية: ولي أمر (حساب دائمًا) أو طفل (يديره
/// ولي أمر بلا حساب، أو مرتبط بحساب عبر دعوة).
class ServerFamilyMember {
  const ServerFamilyMember({
    required this.id,
    required this.familyId,
    required this.profileId,
    required this.role,
    required this.displayName,
    required this.ageYears,
    required this.isMe,
  });

  final String id;
  final String familyId;

  /// معرّف الحساب المرتبط؛ null = مقعد يديره ولي الأمر. لا يُعرض.
  final String? profileId;
  final FamilyRole role;
  final String displayName;
  final int? ageYears;

  /// مقعد صاحب الحساب الحالي نفسه.
  final bool isMe;

  bool get isGuardian => role == FamilyRole.guardian;
  bool get isChild => role == FamilyRole.child;

  /// طفل بلا حساب يديره ولي أمر.
  bool get isGuardianManagedChild => isChild && profileId == null;

  /// طفل مرتبط بحساب قبِل دعوة بنفسه.
  bool get isLinkedChild => isChild && profileId != null;

  bool get statesMinorAge =>
      ageYears != null && ageYears! < kFamilyAdultAgeYears;
  bool get statesAdultAge =>
      ageYears != null && ageYears! >= kFamilyAdultAgeYears;

  @override
  bool operator ==(Object other) =>
      other is ServerFamilyMember &&
      other.id == id &&
      other.familyId == familyId &&
      other.profileId == profileId &&
      other.role == role &&
      other.displayName == displayName &&
      other.ageYears == ageYears &&
      other.isMe == isMe;

  @override
  int get hashCode =>
      Object.hash(id, familyId, profileId, role, displayName, ageYears, isMe);

  @override
  String toString() =>
      'ServerFamilyMember(name: $displayName, role: ${role.name}, '
      'linked: ${profileId != null}, isMe: $isMe)';
}

/// ملخص تقدم مشارك خادميًا لعضو واحد (عدّات فقط).
class MemberProgressSummary {
  const MemberProgressSummary({
    required this.memberId,
    required this.progress,
    required this.updatedBy,
    required this.clientUpdatedAt,
    required this.updatedAt,
  });

  final String memberId;
  final MemberProgress progress;

  /// معرّف حساب آخر محرّر أو null؛ لا يُعرض.
  final String? updatedBy;
  final DateTime? clientUpdatedAt;
  final DateTime updatedAt;
}

/// موافقة مسجلة على مشاركة ملخص تقدم مقعد طفل.
class ProgressConsent {
  const ProgressConsent({
    required this.memberId,
    required this.consentVersion,
    required this.grantedBy,
    required this.grantedAt,
    required this.guardianConfirmedBy,
    required this.guardianConfirmedAt,
  });

  final String memberId;
  final int consentVersion;

  /// معرّف حساب المانح؛ لا يُعرض. للمرتبط هو صاحب المقعد،
  /// وللمُدار ولي أمر في العائلة (يفرضه الخادم).
  final String grantedBy;
  final DateTime grantedAt;

  /// تأكيد ولي الأمر لمرتبط قاصر مذكور العمر؛ null لغير ذلك.
  final String? guardianConfirmedBy;
  final DateTime? guardianConfirmedAt;

  bool get hasGuardianConfirmation => guardianConfirmedBy != null;
}

/// حالة موافقة مقعد طفل كما تُعرض وتُفرض قبل الدفع.
enum ConsentStatus {
  /// لا موافقة مسجلة: لا دفع ولا مشاركة.
  notGranted,

  /// صاحب المقعد المرتبط القاصر منح وبانتظار تأكيد ولي أمر.
  pendingGuardianConfirmation,

  /// موافقة نشطة: الدفع مسموح.
  active,

  /// جدول/دوال الموافقة غير موجودة خادميًا بعد (migration 5
  /// غير مطبقة): المشاركة معطّلة مغلقة ومعلنة.
  unavailable,
}

/// حالة موافقة [member] مرآةً لقاعدة الخادم في migration 5.
/// مقعد ولي أمر لا موافقة له أصلًا ويرجع [ConsentStatus.notGranted]
/// (ملخصه الذاتي خارج نطاق موافقة الأطفال).
ConsentStatus consentStatusFor({
  required ServerFamilyMember member,
  required ProgressConsent? consent,
  required bool consentAvailable,
}) {
  if (!consentAvailable) return ConsentStatus.unavailable;
  if (!member.isChild || consent == null) {
    return ConsentStatus.notGranted;
  }
  if (member.isGuardianManagedChild) {
    // بالغ مُدار لا يوافق عنه ولي أمر أبدًا.
    return member.statesAdultAge
        ? ConsentStatus.notGranted
        : ConsentStatus.active;
  }
  // مرتبط: المنح لصاحب المقعد وحده؛ موافقة مانحها غيره
  // (ولي أمر منح نيابة عنه، أو بيانات خادم متناقضة وصلت من
  // منفذ آخر غير المحوّل الصارم) ليست موافقة أصلًا فلا
  // تُفعّل مشاركة ولا تُعرض معلّقة بانتظار تأكيد مستحيل.
  if (consent.grantedBy != member.profileId) {
    return ConsentStatus.notGranted;
  }
  // تأكيد ولي الأمر شخص ثانٍ حتمًا: تأكيد المانح نفسه
  // (يمنعه قيد الخادم) لا يكمل منح قاصر مرتبط.
  if (member.statesMinorAge &&
      (!consent.hasGuardianConfirmation ||
          consent.guardianConfirmedBy == consent.grantedBy)) {
    return ConsentStatus.pendingGuardianConfirmation;
  }
  return ConsentStatus.active;
}

/// هل يستطيع صاحب الحساب الحالي منح موافقة هذا المقعد؟
/// مُدار: ولي أمر في عائلته وعمره غير بالغ. مرتبط: صاحب
/// المقعد نفسه فقط.
bool canGrantConsent({
  required ServerFamilyMember member,
  required bool iAmGuardianOfFamily,
}) {
  if (!member.isChild) return false;
  if (member.isGuardianManagedChild) {
    return iAmGuardianOfFamily && !member.statesAdultAge;
  }
  return member.isMe;
}

/// هل يستطيع صاحب الحساب الحالي تأكيد موافقة مرتبطة قاصرة؟
/// ولي أمر في العائلة، بعد منح صاحب المقعد، وعمر مذكور دون ١٨.
bool canConfirmConsent({
  required ServerFamilyMember member,
  required ProgressConsent? consent,
  required bool iAmGuardianOfFamily,
}) {
  return member.isLinkedChild &&
      member.statesMinorAge &&
      iAmGuardianOfFamily &&
      !member.isMe &&
      consent != null &&
      !consent.hasGuardianConfirmation &&
      consent.grantedBy == member.profileId;
}

/// الإلغاء أسهل من المنح: صاحب المقعد أو أي ولي أمر في العائلة.
bool canRevokeConsent({
  required ServerFamilyMember member,
  required ProgressConsent? consent,
  required bool iAmGuardianOfFamily,
}) {
  return consent != null && (member.isMe || iAmGuardianOfFamily);
}

/// دعوة انضمام كما يراها ولي الأمر (بيانات وصفية فقط؛ لا كود
/// ولا هاش يصلان العميل بعد الإنشاء أبدًا).
class FamilyInviteInfo {
  const FamilyInviteInfo({
    required this.id,
    required this.familyId,
    required this.role,
    required this.createdBy,
    required this.maxUses,
    required this.uses,
    required this.expiresAt,
    required this.createdAt,
  });

  final String id;
  final String familyId;
  final FamilyRole role;

  /// معرّف حساب المنشئ؛ لا يُعرض. دعوة ولي أُزيل تموت خادميًا
  /// وإن بدت صالحة هنا.
  final String createdBy;
  final int maxUses;
  final int uses;
  final DateTime expiresAt;
  final DateTime createdAt;

  bool isUsableAt(DateTime now) => uses < maxUses && expiresAt.isAfter(now);
}

/// عائلة واحدة بكل ما يراه صاحب الحساب منها: مقعده، والأعضاء
/// المرئيون (الكل لولي الأمر؛ مقعده وحده لطفل مرتبط، فلا
/// يُعدّد إخوته)، وملخصاتهم وموافقاتهم المرئية، ودعوات ولي
/// الأمر الوصفية.
class ServerFamilyView {
  const ServerFamilyView({
    required this.family,
    required this.mySeat,
    required this.members,
    required this.progressByMemberId,
    required this.consentByMemberId,
    required this.invites,
  });

  final ServerFamily family;
  final ServerFamilyMember mySeat;
  final List<ServerFamilyMember> members;
  final Map<String, MemberProgressSummary> progressByMemberId;
  final Map<String, ProgressConsent> consentByMemberId;
  final List<FamilyInviteInfo> invites;

  bool get iAmGuardian => mySeat.isGuardian;

  ServerFamilyMember? memberById(String memberId) {
    for (final member in members) {
      if (member.id == memberId) return member;
    }
    return null;
  }

  ConsentStatus consentStatusOf(
    ServerFamilyMember member, {
    required bool consentAvailable,
  }) => consentStatusFor(
    member: member,
    consent: consentByMemberId[member.id],
    consentAvailable: consentAvailable,
  );
}

/// لقطة عائلات صاحب الحساب بعد تحقق صارم في المحوّل.
class FamilySnapshot {
  const FamilySnapshot({
    required this.userId,
    required this.families,
    required this.consentAvailable,
    required this.fetchedAt,
  });

  /// صاحب اللقطة؛ لقطة حساب آخر لا تُعرض ولا يُبنى عليها فعل.
  final String userId;
  final List<ServerFamilyView> families;

  /// هل جدول/دوال الموافقة موجودة خادميًا؟ false = migration 5
  /// غير مطبقة: مشاركة تقدم الأطفال معطّلة مغلقة ومعلنة.
  final bool consentAvailable;
  final DateTime fetchedAt;

  ServerFamilyView? familyById(String familyId) {
    for (final view in families) {
      if (view.family.id == familyId) return view;
    }
    return null;
  }
}

/// تصنيف فشل مزامنة العائلة للعرض والقرار، بلا نص خادمي خام.
enum FamilySyncErrorKind {
  /// البناء بلا إعداد Supabase: خامل، لا شبكة.
  notConfigured,

  /// لا جلسة صالحة (ضيف/منتهية): لا شبكة، المحلي كامل.
  notSignedIn,

  /// إدخال مستخدم غير صالح رُفض قبل الشبكة.
  validation,

  /// شبكة/مهلة/نقل.
  network,

  /// حد معدل خادمي (429).
  rateLimited,

  /// رفض مصادقة (401): الجلسة تحتاج دخولًا جديدًا.
  unauthorized,

  /// صلاحية مرفوضة خادميًا (RLS): لست ولي أمر هذه العائلة مثلًا.
  forbidden,

  /// خطأ خادم (5xx أو رد غير متوقع).
  server,

  /// بيانات خادم مشوّهة/دور مجهول/حجم مفرط: رُفضت كاملة.
  invalidServerData,

  /// لا موافقة نشطة على مشاركة تقدم هذا الطفل: لم يُدفع شيء.
  consentRequired,

  /// الموافقة غير مفعّلة خادميًا بعد (migration 5 غير مطبقة):
  /// مشاركة تقدم الأطفال معطّلة مغلقة.
  consentUnavailable,

  /// هذا الحساب لا يملك منح/تأكيد/إلغاء هذه الموافقة.
  consentNotAllowed,

  /// كود دعوة خاطئ/منتهٍ/مستهلَك (خطأ عام واحد، لا كاشف).
  invalidInvite,

  /// صاحب الحساب عضو في هذه العائلة أصلًا.
  alreadyMember,

  /// آخر ولي أمر لا يُزال ولا يُخفَض؛ احذف العائلة أو انقل الولاية.
  lastGuardian,

  /// حد خادمي: أعضاء العائلة أو عائلات ولي الأمر.
  limitReached,

  /// النقاط وهدف الورد بيد ولي الأمر؛ حدّث ثم أعد المحاولة.
  guardianControlledFields,

  /// تعارض خادمي (قيد فريد مثلًا).
  conflict,

  /// الهدف لم يعد موجودًا (حُذف من جهاز آخر مثلًا).
  notFound,
}

class FamilySyncException implements Exception {
  const FamilySyncException(this.kind);

  final FamilySyncErrorKind kind;

  @override
  String toString() => 'FamilySyncException(${kind.name})';
}

/// توليد كود دعوة عالي العشوائية: ٣٢ بايت (٢٥٦ بت) base64url
/// بلا حشو. الكود سر عابر: يُعرض مرة واحدة ولا يُحفظ ولا يُطبع.
String generateFamilyInviteCode([Random? random]) {
  final rng = random ?? Random.secure();
  final bytes = [for (var i = 0; i < 32; i++) rng.nextInt(256)];
  return base64UrlEncode(bytes).replaceAll('=', '');
}

/// هاش الكود كما يخزّنه الخادم ويقارنه (SHA-256 hex).
String familyInviteCodeHash(String code) => sha256Hex(utf8.encode(code));

/// شكل كود مقبول قبل الشبكة، مطابق لشرط RPC (١٦..١٢٨ بلا
/// مسافات/تحكم). الفشل هنا يظهر ككود غير صالح، لا كاشفًا.
bool isPlausibleInviteCode(String code) {
  final trimmed = code.trim();
  return trimmed.length >= 16 &&
      trimmed.length <= 128 &&
      !trimmed.runes.any((r) => r <= 0x20 || r == 0x7f);
}

/// منفذ الخادم البعيد: الواجهة الوحيدة التي يعرفها المحرك.
/// التنفيذ الإنتاجي [SupabaseFamilySyncRemote]؛ الاختبارات وهمية
/// بلا شبكة. التنفيذ ملزم بالتحقق الصارم من بيانات الخادم قبل
/// إعادتها، وبرمي [FamilySyncException] مصنّفة، وبعدم إرسال أو
/// استقبال ما لا يلزم (لا هاش دعوة راجعًا، لا كود محفوظًا).
abstract interface class FamilySyncRemote {
  bool get isConfigured;

  Future<FamilySnapshot> fetch(ProgressSyncCredentials credentials);

  /// يرجع معرّف العائلة الجديدة (مقعد المنشئ ولي أمر ذرّيًا).
  Future<String> createFamily(
    ProgressSyncCredentials credentials, {
    required String name,
    String? displayName,
  });

  Future<void> renameFamily(
    ProgressSyncCredentials credentials, {
    required String familyId,
    required String name,
  });

  Future<void> deleteFamily(
    ProgressSyncCredentials credentials, {
    required String familyId,
  });

  /// إضافة طفل يديره ولي الأمر (بلا حساب). لا تقدم يُدفع هنا:
  /// الموافقة أولًا ثم دفع صريح منفصل.
  Future<ServerFamilyMember> addManagedChild(
    ProgressSyncCredentials credentials, {
    required String familyId,
    required String displayName,
    int? ageYears,
  });

  /// تعديل اسم/عمر/دور مقعد. [clearAge] يمسح العمر صراحة.
  Future<ServerFamilyMember> updateMember(
    ProgressSyncCredentials credentials, {
    required String memberId,
    String? displayName,
    int? ageYears,
    bool clearAge = false,
    FamilyRole? role,
  });

  /// فك ربط حساب عن مقعد طفل (يصبح مُدارًا؛ الموافقة والملخص
  /// يُمسحان خادميًا لأن أساس الموافقة تغيّر).
  Future<void> unlinkMember(
    ProgressSyncCredentials credentials, {
    required String memberId,
  });

  /// إزالة مقعد (ولي أمر) أو مغادرة (صاحب المقعد) — العملية
  /// نفسها خادميًا، والصلاحية يفرضها RLS وحارس آخر ولي.
  Future<void> removeMember(
    ProgressSyncCredentials credentials, {
    required String memberId,
  });

  /// إنشاء دعوة أحادية الاستخدام؛ يرجع الكود الصريح مرة واحدة
  /// لعرضه، ولا يحفظه العميل في أي مكان.
  Future<String> createInvite(
    ProgressSyncCredentials credentials, {
    required String familyId,
    required FamilyRole role,
    required Duration validFor,
  });

  Future<void> revokeInvite(
    ProgressSyncCredentials credentials, {
    required String inviteId,
  });

  /// قبول دعوة: انضمام فقط، لا موافقة مشاركة تقدم. يرجع معرّف
  /// المقعد الجديد.
  Future<String> acceptInvite(
    ProgressSyncCredentials credentials, {
    required String code,
    String? displayName,
  });

  Future<void> grantConsent(
    ProgressSyncCredentials credentials, {
    required String memberId,
  });

  Future<void> confirmConsent(
    ProgressSyncCredentials credentials, {
    required String memberId,
  });

  /// يرجع هل وُجدت موافقة فأُلغيت (ومسح الخادم ملخصها).
  Future<bool> revokeConsent(
    ProgressSyncCredentials credentials, {
    required String memberId,
  });

  /// دفع ملخص تقدم عضو. للطفل يشترط المحرك موافقة نشطة قبل
  /// الشبكة ويفرضها الخادم بـtrigger؛ النقاط/الهدف لمرتبط
  /// يبقيان كما على الخادم (بيد ولي الأمر).
  Future<void> pushProgress(
    ProgressSyncCredentials credentials, {
    required String memberId,
    required MemberProgress progress,
  });

  /// حذف الملخص المشارك وحده (الموافقة تبقى).
  Future<void> deleteProgress(
    ProgressSyncCredentials credentials, {
    required String memberId,
  });
}

/// محرك أفعال العائلة الخادمية: اعتمادا جلسة صالحة لكل فعل،
/// تحقق إدخال وموافقة قبل الشبكة، وتصنيف فشل آمن. لا حالة
/// دائمة هنا ولا شبكة إلا بفعل صريح من المتحكم/الواجهة.
class FamilySyncEngine {
  FamilySyncEngine({
    required this._remote,
    required this._credentialsProvider,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final FamilySyncRemote _remote;
  final Future<ProgressSyncCredentials?> Function() _credentialsProvider;
  final DateTime Function() _clock;

  bool get isConfigured => _remote.isConfigured;

  Future<ProgressSyncCredentials> _credentials() async {
    if (!_remote.isConfigured) {
      throw const FamilySyncException(FamilySyncErrorKind.notConfigured);
    }
    final credentials = await _credentialsProvider();
    if (credentials == null) {
      throw const FamilySyncException(FamilySyncErrorKind.notSignedIn);
    }
    return credentials;
  }

  Future<FamilySnapshot> load() async {
    final credentials = await _credentials();
    return _remote.fetch(credentials);
  }

  Future<String> createFamily({
    required String name,
    String? displayName,
  }) async {
    final validName = validateFamilyInputName(
      name,
      maxLength: kFamilyNameMaxLength,
    );
    final validDisplay = displayName == null
        ? null
        : validateFamilyInputName(
            displayName,
            maxLength: kFamilyMemberNameMaxLength,
          );
    if (validName == null ||
        (displayName != null &&
            displayName.trim().isNotEmpty &&
            validDisplay == null)) {
      throw const FamilySyncException(FamilySyncErrorKind.validation);
    }
    final credentials = await _credentials();
    return _remote.createFamily(
      credentials,
      name: validName,
      displayName: validDisplay,
    );
  }

  Future<void> renameFamily({
    required String familyId,
    required String name,
  }) async {
    final validName = validateFamilyInputName(
      name,
      maxLength: kFamilyNameMaxLength,
    );
    if (validName == null) {
      throw const FamilySyncException(FamilySyncErrorKind.validation);
    }
    final credentials = await _credentials();
    await _remote.renameFamily(
      credentials,
      familyId: familyId,
      name: validName,
    );
  }

  Future<void> deleteFamily({required String familyId}) async {
    final credentials = await _credentials();
    await _remote.deleteFamily(credentials, familyId: familyId);
  }

  Future<ServerFamilyMember> addManagedChild({
    required String familyId,
    required String displayName,
    int? ageYears,
  }) async {
    final validName = validateFamilyInputName(
      displayName,
      maxLength: kFamilyMemberNameMaxLength,
    );
    // بالغ لا يُضاف مقعدًا مُدارًا: ينضم بدعوة ويوافق بنفسه.
    if (validName == null ||
        !isValidFamilyAge(ageYears) ||
        (ageYears != null && ageYears >= kFamilyAdultAgeYears)) {
      throw const FamilySyncException(FamilySyncErrorKind.validation);
    }
    final credentials = await _credentials();
    return _remote.addManagedChild(
      credentials,
      familyId: familyId,
      displayName: validName,
      ageYears: ageYears,
    );
  }

  Future<ServerFamilyMember> updateMember({
    required ServerFamilyMember member,
    String? displayName,
    int? ageYears,
    bool clearAge = false,
    FamilyRole? role,
  }) async {
    final validName = displayName == null
        ? null
        : validateFamilyInputName(
            displayName,
            maxLength: kFamilyMemberNameMaxLength,
          );
    final effectiveRole = role ?? member.role;
    final effectiveAge = clearAge ? null : (ageYears ?? member.ageYears);
    if ((displayName != null && validName == null) ||
        !isValidFamilyAge(effectiveAge) ||
        // ولي أمر مذكور العمر يجب أن يكون بالغًا.
        (effectiveRole == FamilyRole.guardian &&
            effectiveAge != null &&
            effectiveAge < kFamilyAdultAgeYears) ||
        // ترقية مقعد مُدار لولي أمر مستحيلة: الولي حساب دائمًا.
        (effectiveRole == FamilyRole.guardian && member.profileId == null)) {
      throw const FamilySyncException(FamilySyncErrorKind.validation);
    }
    final credentials = await _credentials();
    return _remote.updateMember(
      credentials,
      memberId: member.id,
      displayName: validName,
      ageYears: ageYears,
      clearAge: clearAge,
      role: role,
    );
  }

  Future<void> unlinkMember({required String memberId}) async {
    final credentials = await _credentials();
    await _remote.unlinkMember(credentials, memberId: memberId);
  }

  Future<void> removeMember({required String memberId}) async {
    final credentials = await _credentials();
    await _remote.removeMember(credentials, memberId: memberId);
  }

  /// دعوة أحادية الاستخدام بعمر ١ ساعة..٧ أيام (قيد الخادم).
  Future<String> createInvite({
    required String familyId,
    required FamilyRole role,
    required Duration validFor,
  }) async {
    if (validFor < const Duration(hours: 1) ||
        validFor > const Duration(days: 7)) {
      throw const FamilySyncException(FamilySyncErrorKind.validation);
    }
    final credentials = await _credentials();
    return _remote.createInvite(
      credentials,
      familyId: familyId,
      role: role,
      validFor: validFor,
    );
  }

  Future<void> revokeInvite({required String inviteId}) async {
    final credentials = await _credentials();
    await _remote.revokeInvite(credentials, inviteId: inviteId);
  }

  Future<String> acceptInvite({
    required String code,
    String? displayName,
  }) async {
    if (!isPlausibleInviteCode(code)) {
      // شكل مستحيل يظهر ككود غير صالح، بلا شبكة وبلا كاشف.
      throw const FamilySyncException(FamilySyncErrorKind.invalidInvite);
    }
    final validDisplay = displayName == null
        ? null
        : validateFamilyInputName(
            displayName,
            maxLength: kFamilyMemberNameMaxLength,
          );
    if (displayName != null &&
        displayName.trim().isNotEmpty &&
        validDisplay == null) {
      throw const FamilySyncException(FamilySyncErrorKind.validation);
    }
    final credentials = await _credentials();
    return _remote.acceptInvite(
      credentials,
      code: code.trim(),
      displayName: validDisplay,
    );
  }

  /// العضو يجب أن يكون عضو عائلة العرض نفسه ببياناته نفسها:
  /// عرض عائلة أنا وليّها لا يمنح سلطة على مقعد عائلة أخرى،
  /// ومعرّف مقعد وحده ببيانات مزيّفة (عمر/حساب/دور مختلف) لا
  /// يبني موافقة أو دفعًا على موافقة المقعد الحقيقي. الخادم
  /// يفرض RLS أصلًا؛ هذا إغلاق عميل قبل الشبكة كما وعدت الطبقة.
  void _requireMemberInView(
    ServerFamilyView view,
    ServerFamilyMember member,
    FamilySyncErrorKind kind,
  ) {
    if (member.familyId != view.family.id || !view.members.contains(member)) {
      throw FamilySyncException(kind);
    }
  }

  /// بيانات الاعتماد يجب أن تكون لصاحب العرض نفسه: تبدّل حساب
  /// أثناء الفعل (قبل جلب البيانات) كان ينفّذ منح/دفع/حذف
  /// مبنيًا على لقطة حساب ببيانات حساب آخر، والخادم وحده كان
  /// يرفض أغلبها — وولي ثانٍ في العائلة نفسها كان يمرّر بعضها
  /// باسمه. فشل مغلق قبل الشبكة.
  void _requireViewOwner(
    ServerFamilyView view,
    ProgressSyncCredentials credentials,
    FamilySyncErrorKind kind,
  ) {
    if (credentials.userId != view.mySeat.profileId) {
      throw FamilySyncException(kind);
    }
  }

  Future<void> grantConsent({
    required ServerFamilyView view,
    required ServerFamilyMember member,
    required bool consentAvailable,
  }) async {
    _requireMemberInView(view, member, FamilySyncErrorKind.consentNotAllowed);
    if (!consentAvailable) {
      throw const FamilySyncException(FamilySyncErrorKind.consentUnavailable);
    }
    if (!canGrantConsent(
      member: member,
      iAmGuardianOfFamily: view.iAmGuardian,
    )) {
      throw const FamilySyncException(FamilySyncErrorKind.consentNotAllowed);
    }
    final credentials = await _credentials();
    _requireViewOwner(view, credentials, FamilySyncErrorKind.consentNotAllowed);
    await _remote.grantConsent(credentials, memberId: member.id);
  }

  Future<void> confirmConsent({
    required ServerFamilyView view,
    required ServerFamilyMember member,
    required bool consentAvailable,
  }) async {
    _requireMemberInView(view, member, FamilySyncErrorKind.consentNotAllowed);
    if (!consentAvailable) {
      throw const FamilySyncException(FamilySyncErrorKind.consentUnavailable);
    }
    if (!canConfirmConsent(
      member: member,
      consent: view.consentByMemberId[member.id],
      iAmGuardianOfFamily: view.iAmGuardian,
    )) {
      throw const FamilySyncException(FamilySyncErrorKind.consentNotAllowed);
    }
    final credentials = await _credentials();
    _requireViewOwner(view, credentials, FamilySyncErrorKind.consentNotAllowed);
    await _remote.confirmConsent(credentials, memberId: member.id);
  }

  Future<bool> revokeConsent({
    required ServerFamilyView view,
    required ServerFamilyMember member,
    required bool consentAvailable,
  }) async {
    _requireMemberInView(view, member, FamilySyncErrorKind.consentNotAllowed);
    if (!consentAvailable) {
      throw const FamilySyncException(FamilySyncErrorKind.consentUnavailable);
    }
    if (!canRevokeConsent(
      member: member,
      consent: view.consentByMemberId[member.id],
      iAmGuardianOfFamily: view.iAmGuardian,
    )) {
      throw const FamilySyncException(FamilySyncErrorKind.consentNotAllowed);
    }
    final credentials = await _credentials();
    _requireViewOwner(view, credentials, FamilySyncErrorKind.consentNotAllowed);
    return _remote.revokeConsent(credentials, memberId: member.id);
  }

  /// دفع ملخص طفل: موافقة نشطة شرط قبل الشبكة (والخادم يفرضها
  /// مجددًا). دفع ملخص مقعد ولي أمر الذاتي خارج نطاق موافقة
  /// الأطفال ولا يمر من هنا إلا لصاحب المقعد نفسه.
  Future<void> pushProgress({
    required ServerFamilyView view,
    required ServerFamilyMember member,
    required MemberProgress progress,
    required bool consentAvailable,
  }) async {
    _requireMemberInView(view, member, FamilySyncErrorKind.forbidden);
    progress.validate();
    if (member.isChild) {
      final status = view.consentStatusOf(
        member,
        consentAvailable: consentAvailable,
      );
      if (status == ConsentStatus.unavailable) {
        throw const FamilySyncException(FamilySyncErrorKind.consentUnavailable);
      }
      if (status != ConsentStatus.active) {
        throw const FamilySyncException(FamilySyncErrorKind.consentRequired);
      }
      // من يدفع: ولي أمر لمُدار، وصاحب المقعد أو ولي أمر
      // لمرتبط (النقاط/الهدف بيد الولي خادميًا على أي حال).
      if (!view.iAmGuardian && !member.isMe) {
        throw const FamilySyncException(FamilySyncErrorKind.forbidden);
      }
    } else if (!member.isMe) {
      throw const FamilySyncException(FamilySyncErrorKind.forbidden);
    }
    final credentials = await _credentials();
    _requireViewOwner(view, credentials, FamilySyncErrorKind.forbidden);
    await _remote.pushProgress(
      credentials,
      memberId: member.id,
      progress: progress,
    );
  }

  Future<void> deleteProgress({
    required ServerFamilyView view,
    required ServerFamilyMember member,
  }) async {
    _requireMemberInView(view, member, FamilySyncErrorKind.forbidden);
    if (!view.iAmGuardian && !member.isMe) {
      throw const FamilySyncException(FamilySyncErrorKind.forbidden);
    }
    final credentials = await _credentials();
    _requireViewOwner(view, credentials, FamilySyncErrorKind.forbidden);
    await _remote.deleteProgress(credentials, memberId: member.id);
  }

  DateTime now() => _clock();
}

/// متحكم واجهة العائلة الخادمية: لقطة وخطأ مصنّف وحالة انشغال،
/// بلا أي محتوى في السجلات. كل فعل صريح؛ بعد نجاح فعل تُعاد
/// قراءة اللقطة من الخادم فتكون الواجهة على الحقيقة لا على
/// تخمين محلي. فشل إعادة القراءة يعلن خطأه ويبقي اللقطة
/// السابقة معلّمة قديمة ([snapshotStale]).
class FamilySyncController extends ChangeNotifier {
  FamilySyncController(this._engine);

  /// ربط إنتاجي بحساب التطبيق الحي نفسه (لا نسخة ثانية تتنازع
  /// توكن التحديث الدوّار) وإعداد بناء Supabase نفسه.
  factory FamilySyncController.withAccount({
    required AccountController account,
    required SupabaseAuthConfig config,
    http.Client? httpClient,
  }) {
    return FamilySyncController(
      FamilySyncEngine(
        remote: SupabaseFamilySyncRemote(
          config: config,
          httpClient: httpClient,
        ),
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

  final FamilySyncEngine _engine;

  FamilySnapshot? _snapshot;
  FamilySyncErrorKind? _lastError;
  bool _busy = false;
  bool _snapshotStale = false;
  bool _disposed = false;

  /// جيل الحساب الحالي: مسح لتبدّل حساب أثناء فعل جارٍ يبطل
  /// نشر نتيجته (لقطة/خطأ/كود دعوة) للحساب التالي.
  int _generation = 0;

  bool get isConfigured => _engine.isConfigured;
  FamilySnapshot? get snapshot => _snapshot;
  FamilySyncErrorKind? get lastError => _lastError;
  bool get isBusy => _busy;

  /// لقطة سابقة لم تنجح إعادة قراءتها بعد فعل: تُعرض مع تنبيه
  /// لا كحقيقة حالية.
  bool get snapshotStale => _snapshotStale;

  /// مسح اللقطة والخطأ عند تبدّل الحساب أو الخروج، حتى لا يرى
  /// حسابٌ عائلةَ حساب سابق على الجهاز نفسه.
  void clearForAccountChange() {
    _generation++;
    if (_snapshot == null && _lastError == null && !_snapshotStale) {
      return;
    }
    _snapshot = null;
    _lastError = null;
    _snapshotStale = false;
    _notify();
  }

  Future<bool> load() {
    final generation = _generation;
    return _run(() async {
      final snapshot = await _engine.load();
      if (generation != _generation) return;
      _snapshot = snapshot;
      _snapshotStale = false;
    });
  }

  Future<bool> createFamily({required String name, String? displayName}) =>
      _mutate(() => _engine.createFamily(name: name, displayName: displayName));

  Future<bool> renameFamily({required String familyId, required String name}) =>
      _mutate(() => _engine.renameFamily(familyId: familyId, name: name));

  Future<bool> deleteFamily({required String familyId}) =>
      _mutate(() => _engine.deleteFamily(familyId: familyId));

  Future<bool> addManagedChild({
    required String familyId,
    required String displayName,
    int? ageYears,
  }) => _mutate(
    () => _engine.addManagedChild(
      familyId: familyId,
      displayName: displayName,
      ageYears: ageYears,
    ),
  );

  Future<bool> updateMember({
    required ServerFamilyMember member,
    String? displayName,
    int? ageYears,
    bool clearAge = false,
    FamilyRole? role,
  }) => _mutate(
    () => _engine.updateMember(
      member: member,
      displayName: displayName,
      ageYears: ageYears,
      clearAge: clearAge,
      role: role,
    ),
  );

  Future<bool> unlinkMember({required String memberId}) =>
      _mutate(() => _engine.unlinkMember(memberId: memberId));

  Future<bool> removeMember({required String memberId}) =>
      _mutate(() => _engine.removeMember(memberId: memberId));

  /// يرجع كود الدعوة لعرضه مرة واحدة، أو null عند فشل مصنّف.
  Future<String?> createInvite({
    required String familyId,
    required FamilyRole role,
    required Duration validFor,
  }) async {
    String? code;
    final ok = await _mutate(() async {
      code = await _engine.createInvite(
        familyId: familyId,
        role: role,
        validFor: validFor,
      );
      return null;
    });
    return ok ? code : null;
  }

  Future<bool> revokeInvite({required String inviteId}) =>
      _mutate(() => _engine.revokeInvite(inviteId: inviteId));

  Future<bool> acceptInvite({required String code, String? displayName}) =>
      _mutate(() => _engine.acceptInvite(code: code, displayName: displayName));

  Future<bool> grantConsent({
    required ServerFamilyView view,
    required ServerFamilyMember member,
  }) => _mutate(
    () => _engine.grantConsent(
      view: view,
      member: member,
      consentAvailable: _snapshot?.consentAvailable ?? false,
    ),
  );

  Future<bool> confirmConsent({
    required ServerFamilyView view,
    required ServerFamilyMember member,
  }) => _mutate(
    () => _engine.confirmConsent(
      view: view,
      member: member,
      consentAvailable: _snapshot?.consentAvailable ?? false,
    ),
  );

  Future<bool> revokeConsent({
    required ServerFamilyView view,
    required ServerFamilyMember member,
  }) => _mutate(
    () => _engine.revokeConsent(
      view: view,
      member: member,
      consentAvailable: _snapshot?.consentAvailable ?? false,
    ),
  );

  Future<bool> pushProgress({
    required ServerFamilyView view,
    required ServerFamilyMember member,
    required MemberProgress progress,
  }) => _mutate(
    () => _engine.pushProgress(
      view: view,
      member: member,
      progress: progress,
      consentAvailable: _snapshot?.consentAvailable ?? false,
    ),
  );

  Future<bool> deleteProgress({
    required ServerFamilyView view,
    required ServerFamilyMember member,
  }) => _mutate(() => _engine.deleteProgress(view: view, member: member));

  /// فعل واحد في كل مرة: ضغطة مزدوجة لا تطلق طلبين. خطأ الفعل
  /// يصنّف ويبقى اللقطة كما هي؛ نجاحه يعيد القراءة، وفشل
  /// إعادة القراءة وحده يعلّم اللقطة قديمة ولا ينفي نجاح الفعل.
  Future<bool> _mutate(Future<Object?> Function() action) async {
    if (_busy) return false;
    final generation = _generation;
    _busy = true;
    _lastError = null;
    _notify();
    try {
      await action();
    } on FamilySyncException catch (e) {
      if (generation == _generation) _lastError = e.kind;
      _busy = false;
      _notify();
      return false;
    } catch (_) {
      if (generation == _generation) {
        _lastError = FamilySyncErrorKind.server;
      }
      _busy = false;
      _notify();
      return false;
    }
    if (generation != _generation) {
      // تبدّل الحساب أثناء الفعل: نجاحه خادميًا لحسابه، لكن
      // لقطته لا تُقرأ ولا تُنشر في جلسة الحساب التالي.
      _busy = false;
      _notify();
      return false;
    }
    try {
      final snapshot = await _engine.load();
      if (generation == _generation) {
        _snapshot = snapshot;
        _snapshotStale = false;
      }
    } on FamilySyncException catch (e) {
      if (generation == _generation) {
        _lastError = e.kind;
        _snapshotStale = _snapshot != null;
      }
    } catch (_) {
      if (generation == _generation) {
        _lastError = FamilySyncErrorKind.server;
        _snapshotStale = _snapshot != null;
      }
    }
    _busy = false;
    _notify();
    return generation == _generation;
  }

  Future<bool> _run(Future<void> Function() action) async {
    if (_busy) return false;
    final generation = _generation;
    _busy = true;
    _lastError = null;
    _notify();
    try {
      await action();
      _busy = false;
      _notify();
      return generation == _generation;
    } on FamilySyncException catch (e) {
      if (generation == _generation) _lastError = e.kind;
      _busy = false;
      _notify();
      return false;
    } catch (_) {
      if (generation == _generation) {
        _lastError = FamilySyncErrorKind.server;
      }
      _busy = false;
      _notify();
      return false;
    }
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

/// محوّل PostgREST لجداول العائلة ودوالها، بحزمة `http`
/// الموجودة أصلًا وبلا حزمة Supabase، على نمط محوّل مزامنة
/// التقدم. كل رد يُتحقق منه صارمًا قبل أن يراه المحرك: معرّف
/// غير UUID أو دور مجهول أو نطاق مستحيل أو تكرار أو صف لعائلة/
/// عضو غير مرئي أو حجم مفرط = رفض كامل. لا يُطلب هاش دعوة
/// راجعًا أبدًا، ولا يُعاد نص خادمي خام في أي خطأ.
class SupabaseFamilySyncRemote implements FamilySyncRemote {
  SupabaseFamilySyncRemote({
    required this.config,
    this._httpClient,
    this.timeout = const Duration(seconds: 20),
    DateTime Function()? clock,
    this._random,
  }) : _clock = clock ?? DateTime.now;

  final SupabaseAuthConfig config;
  final Duration timeout;
  final http.Client? _httpClient;
  final DateTime Function() _clock;
  final Random? _random;

  static const int _pageSize = 200;
  static const int _idChunkSize = 50;
  static const int _maxSeatRows = 500;
  static const int _maxMemberRows = 2500;
  static const int _maxInviteRows = 500;
  static const int _maxResponseBytes = 1024 * 1024;

  static const String _memberColumns =
      'id,family_id,profile_id,role,display_name,age_years,'
      'created_at,updated_at';
  static const String _familyColumns =
      'id,name,created_by,created_at,updated_at';
  static const String _progressColumns =
      'member_id,memorized_ayahs,wird_target_ayahs,'
      'wird_done_ayahs,points,updated_by,client_updated_at,updated_at';
  static const String _consentColumns =
      'member_id,scope,consent_version,granted_by,granted_at,'
      'guardian_confirmed_by,guardian_confirmed_at';
  // بلا code_hash عمدًا: الهاش لا يغادر الخادم إلى العميل أبدًا.
  static const String _inviteColumns =
      'id,family_id,role,created_by,max_uses,uses,expires_at,created_at';

  static final RegExp _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
    r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  @override
  bool get isConfigured => config.isConfigured;

  Uri _endpoint(String path, [Map<String, String>? query]) =>
      config.baseUri!.replace(path: '/rest/v1/$path', queryParameters: query);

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
      throw const FamilySyncException(FamilySyncErrorKind.notConfigured);
    }
  }

  FamilySyncException _invalid() =>
      const FamilySyncException(FamilySyncErrorKind.invalidServerData);

  @override
  Future<FamilySnapshot> fetch(ProgressSyncCredentials credentials) async {
    _requireConfigured();
    final userId = credentials.userId;
    if (!_uuidPattern.hasMatch(userId)) throw _invalid();

    // ١) مقاعد صاحب الحساب: منها تُعرف عائلاته وأدواره فيها.
    final seatRows = await _fetchPaged(
      'family_members',
      credentials,
      query: {
        'select': _memberColumns,
        'profile_id': 'eq.$userId',
        'order': 'created_at.asc,id.asc',
      },
      maxRows: _maxSeatRows,
    );
    final mySeats = <String, ServerFamilyMember>{};
    for (final row in seatRows) {
      final seat = _parseMember(row, userId);
      if (!seat.isMe || mySeats.containsKey(seat.familyId)) {
        throw _invalid();
      }
      mySeats[seat.familyId] = seat;
    }
    if (mySeats.isEmpty) {
      // لا عائلات بعد، لكن حالة الموافقة تُفحص فعليًا لا تُفترض:
      // إعلان «المشاركة غير مفعّلة» يجب أن يظهر قبل إنشاء أول
      // عائلة وإضافة أول طفل، لا بعدها.
      return FamilySnapshot(
        userId: userId,
        families: const [],
        consentAvailable: await _probeConsentAvailable(credentials),
        fetchedAt: _clock(),
      );
    }

    // ٢) صفوف العائلات نفسها؛ يجب أن تطابق مقاعدي تمامًا.
    final families = <String, ServerFamily>{};
    for (final chunk in _chunks(mySeats.keys.toList())) {
      final rows = await _fetchPaged(
        'families',
        credentials,
        query: {
          'select': _familyColumns,
          'id': 'in.(${chunk.join(',')})',
          'order': 'created_at.asc,id.asc',
        },
        maxRows: _maxSeatRows,
      );
      for (final row in rows) {
        final family = _parseFamily(row);
        if (!mySeats.containsKey(family.id) ||
            families.containsKey(family.id)) {
          throw _invalid();
        }
        families[family.id] = family;
      }
    }
    if (families.length != mySeats.length) throw _invalid();

    // ٣) أعضاء عائلات أنا وليٌّ فيها (RLS يخفي الإخوة عن طفل
    // مرتبط، فلا يُطلبون أصلًا هناك).
    final guardianFamilyIds = [
      for (final seat in mySeats.values)
        if (seat.isGuardian) seat.familyId,
    ];
    final membersByFamily = <String, List<ServerFamilyMember>>{
      for (final seat in mySeats.values) seat.familyId: [seat],
    };
    if (guardianFamilyIds.isNotEmpty) {
      final seenMemberIds = <String>{};
      final fetched = <String, List<ServerFamilyMember>>{};
      for (final chunk in _chunks(guardianFamilyIds)) {
        final rows = await _fetchPaged(
          'family_members',
          credentials,
          query: {
            'select': _memberColumns,
            'family_id': 'in.(${chunk.join(',')})',
            'order': 'family_id.asc,created_at.asc,id.asc',
          },
          maxRows: _maxMemberRows,
        );
        for (final row in rows) {
          final member = _parseMember(row, userId);
          if (!guardianFamilyIds.contains(member.familyId) ||
              !seenMemberIds.add(member.id)) {
            throw _invalid();
          }
          fetched.putIfAbsent(member.familyId, () => []).add(member);
        }
      }
      for (final familyId in guardianFamilyIds) {
        final members = fetched[familyId];
        if (members == null ||
            members.length > kFamilyMaxMembersPerFamily ||
            !members.any((m) => m.isGuardian) ||
            !members.any((m) => m.id == mySeats[familyId]!.id && m.isMe)) {
          throw _invalid();
        }
        final profileSeats = <String>{};
        for (final member in members) {
          final profileId = member.profileId;
          if (profileId != null && !profileSeats.add(profileId)) {
            throw _invalid();
          }
        }
        membersByFamily[familyId] = members;
      }
    }

    final visibleMembers = <String, ServerFamilyMember>{
      for (final members in membersByFamily.values)
        for (final member in members) member.id: member,
    };

    // ٤) ملخصات الأعضاء المرئيين فقط.
    final progressByMember = <String, MemberProgressSummary>{};
    for (final chunk in _chunks(visibleMembers.keys.toList())) {
      final rows = await _fetchPaged(
        'member_progress',
        credentials,
        query: {
          'select': _progressColumns,
          'member_id': 'in.(${chunk.join(',')})',
          'order': 'member_id.asc',
        },
        maxRows: _maxMemberRows,
      );
      for (final row in rows) {
        final summary = _parseProgress(row);
        if (!visibleMembers.containsKey(summary.memberId) ||
            progressByMember.containsKey(summary.memberId)) {
          throw _invalid();
        }
        progressByMember[summary.memberId] = summary;
      }
    }

    // ٥) موافقات الأطفال المرئيين. غياب الجدول (migration 5
    // غير مطبقة) تعذّر معلن يغلق المشاركة ولا يكسر الباقي؛
    // أي فشل آخر يفشل التحميل كله.
    final visibleChildIds = [
      for (final member in visibleMembers.values)
        if (member.isChild) member.id,
    ];
    final consentByMember = <String, ProgressConsent>{};
    var consentAvailable = true;
    if (visibleChildIds.isNotEmpty) {
      try {
        for (final chunk in _chunks(visibleChildIds)) {
          final rows = await _fetchPaged(
            'family_progress_consents',
            credentials,
            query: {
              'select': _consentColumns,
              'member_id': 'in.(${chunk.join(',')})',
              'order': 'member_id.asc',
            },
            maxRows: _maxMemberRows,
            consentEndpoint: true,
          );
          for (final row in rows) {
            final consent = _parseConsent(row);
            final member = visibleMembers[consent.memberId];
            if (member == null ||
                !member.isChild ||
                consentByMember.containsKey(consent.memberId) ||
                (member.isLinkedChild &&
                    consent.grantedBy != member.profileId)) {
              throw _invalid();
            }
            consentByMember[consent.memberId] = consent;
          }
        }
      } on FamilySyncException catch (e) {
        if (e.kind != FamilySyncErrorKind.consentUnavailable) rethrow;
        consentAvailable = false;
        consentByMember.clear();
      }
    } else {
      // لا أطفال مرئيون بعد (عائلة أولياء فقط مثلًا): الحالة
      // تُفحص لا تُفترض متاحة، فيظهر إعلان التعذّر قبل إضافة
      // أول طفل لا بعدها.
      consentAvailable = await _probeConsentAvailable(credentials);
    }

    // ٦) دعوات عائلات الولاية (وصفية فقط، بلا هاش). الدفعة
    // عشر عائلات لا خمسون: سقف الدعوات للعائلة ٥٠ وسقف الجلب
    // ٥٠٠ صف للدفعة، فحسابٌ وليٌّ في أكثر من عشر عائلات (حالة
    // سمح بها الخادم قبل سقف migration 11) بدعوات كاملة كان
    // يرفض اللقطة كلها رغم سلامة كل عائلة وحدها — بما فيها
    // الشاشة التي يغادر منها أو يلغي الدعوات.
    final invitesByFamily = <String, List<FamilyInviteInfo>>{};
    if (guardianFamilyIds.isNotEmpty) {
      final seenInviteIds = <String>{};
      for (final chunk in _chunks(
        guardianFamilyIds,
        size: _maxInviteRows ~/ kFamilyMaxMembersPerFamily,
      )) {
        final rows = await _fetchPaged(
          'family_invites',
          credentials,
          query: {
            'select': _inviteColumns,
            'family_id': 'in.(${chunk.join(',')})',
            'order': 'expires_at.asc,id.asc',
          },
          maxRows: _maxInviteRows,
        );
        for (final row in rows) {
          final invite = _parseInvite(row);
          if (!guardianFamilyIds.contains(invite.familyId) ||
              !seenInviteIds.add(invite.id)) {
            throw _invalid();
          }
          invitesByFamily.putIfAbsent(invite.familyId, () => []).add(invite);
        }
      }
    }

    final views = <ServerFamilyView>[];
    for (final family in families.values) {
      final members = [...membersByFamily[family.id]!]
        ..sort((a, b) {
          if (a.isGuardian != b.isGuardian) return a.isGuardian ? -1 : 1;
          final byName = a.displayName.compareTo(b.displayName);
          return byName != 0 ? byName : a.id.compareTo(b.id);
        });
      views.add(
        ServerFamilyView(
          family: family,
          mySeat: members.firstWhere((m) => m.isMe),
          members: List.unmodifiable(members),
          progressByMemberId: Map.unmodifiable({
            for (final member in members)
              if (progressByMember.containsKey(member.id))
                member.id: progressByMember[member.id]!,
          }),
          consentByMemberId: Map.unmodifiable({
            for (final member in members)
              if (consentByMember.containsKey(member.id))
                member.id: consentByMember[member.id]!,
          }),
          invites: List.unmodifiable(invitesByFamily[family.id] ?? const []),
        ),
      );
    }
    views.sort((a, b) {
      final byCreated = a.family.createdAt.compareTo(b.family.createdAt);
      return byCreated != 0 ? byCreated : a.family.id.compareTo(b.family.id);
    });
    return FamilySnapshot(
      userId: userId,
      families: List.unmodifiable(views),
      consentAvailable: consentAvailable,
      fetchedAt: _clock(),
    );
  }

  @override
  Future<String> createFamily(
    ProgressSyncCredentials credentials, {
    required String name,
    String? displayName,
  }) async {
    _requireConfigured();
    final result = await _rpc(credentials, 'create_family', {
      'p_name': name,
      'p_display_name': displayName,
    });
    if (result is! String || !_uuidPattern.hasMatch(result)) {
      throw _invalid();
    }
    return result;
  }

  @override
  Future<void> renameFamily(
    ProgressSyncCredentials credentials, {
    required String familyId,
    required String name,
  }) async {
    _requireConfigured();
    final rows = await _sendRows(
      credentials,
      (client) => client.patch(
        _endpoint('families', {'id': 'eq.$familyId', 'select': _familyColumns}),
        headers: _headers(credentials, prefer: 'return=representation'),
        body: jsonEncode({'name': name}),
      ),
    );
    if (rows.isEmpty) {
      throw const FamilySyncException(FamilySyncErrorKind.notFound);
    }
    if (rows.length != 1 || _parseFamily(rows.single).id != familyId) {
      throw _invalid();
    }
  }

  @override
  Future<void> deleteFamily(
    ProgressSyncCredentials credentials, {
    required String familyId,
  }) async {
    _requireConfigured();
    await _deleteOne(
      credentials,
      table: 'families',
      idField: 'id',
      id: familyId,
    );
  }

  /// حذف صف واحد مع إثبات الحذف: PostgREST يرد نجاحًا فارغًا
  /// عند حذف صفر صفوف (هدف غائب أو RLS يخفيه)، وادعاء حذف لم
  /// يحدث أسوأ من خطأ صريح. صفر صفوف = غير موجود، وأكثر من
  /// صف أو معرّف مختلف = بيانات خادم مشوّهة.
  Future<void> _deleteOne(
    ProgressSyncCredentials credentials, {
    required String table,
    required String idField,
    required String id,
  }) async {
    final rows = await _sendRows(
      credentials,
      (client) => client.delete(
        _endpoint(table, {idField: 'eq.$id', 'select': idField}),
        headers: _headers(credentials, prefer: 'return=representation'),
      ),
    );
    if (rows.isEmpty) {
      throw const FamilySyncException(FamilySyncErrorKind.notFound);
    }
    if (rows.length != 1 || rows.single[idField] != id) throw _invalid();
  }

  @override
  Future<ServerFamilyMember> addManagedChild(
    ProgressSyncCredentials credentials, {
    required String familyId,
    required String displayName,
    int? ageYears,
  }) async {
    _requireConfigured();
    final rows = await _sendRows(
      credentials,
      (client) => client.post(
        _endpoint('family_members', {'select': _memberColumns}),
        headers: _headers(credentials, prefer: 'return=representation'),
        body: jsonEncode({
          'family_id': familyId,
          'profile_id': null,
          'role': 'child',
          'display_name': displayName,
          'age_years': ageYears,
        }),
      ),
    );
    if (rows.length != 1) throw _invalid();
    final member = _parseMember(rows.single, credentials.userId);
    if (member.familyId != familyId ||
        !member.isGuardianManagedChild ||
        member.displayName != displayName ||
        member.ageYears != ageYears) {
      throw _invalid();
    }
    return member;
  }

  @override
  Future<ServerFamilyMember> updateMember(
    ProgressSyncCredentials credentials, {
    required String memberId,
    String? displayName,
    int? ageYears,
    bool clearAge = false,
    FamilyRole? role,
  }) async {
    _requireConfigured();
    final body = <String, Object?>{
      'display_name': ?displayName,
      if (clearAge) 'age_years': null else 'age_years': ?ageYears,
      'role': ?role?.name,
    };
    if (body.isEmpty) {
      throw const FamilySyncException(FamilySyncErrorKind.validation);
    }
    final rows = await _sendRows(
      credentials,
      (client) => client.patch(
        _endpoint('family_members', {
          'id': 'eq.$memberId',
          'select': _memberColumns,
        }),
        headers: _headers(credentials, prefer: 'return=representation'),
        body: jsonEncode(body),
      ),
    );
    if (rows.isEmpty) {
      throw const FamilySyncException(FamilySyncErrorKind.notFound);
    }
    if (rows.length != 1) throw _invalid();
    final member = _parseMember(rows.single, credentials.userId);
    if (member.id != memberId) throw _invalid();
    return member;
  }

  @override
  Future<void> unlinkMember(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {
    _requireConfigured();
    final rows = await _sendRows(
      credentials,
      (client) => client.patch(
        _endpoint('family_members', {
          'id': 'eq.$memberId',
          'select': _memberColumns,
        }),
        headers: _headers(credentials, prefer: 'return=representation'),
        body: jsonEncode({'profile_id': null}),
      ),
    );
    if (rows.isEmpty) {
      throw const FamilySyncException(FamilySyncErrorKind.notFound);
    }
    if (rows.length != 1) throw _invalid();
    final member = _parseMember(rows.single, credentials.userId);
    if (member.id != memberId || member.profileId != null) {
      throw _invalid();
    }
  }

  @override
  Future<void> removeMember(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {
    _requireConfigured();
    await _deleteOne(
      credentials,
      table: 'family_members',
      idField: 'id',
      id: memberId,
    );
  }

  @override
  Future<String> createInvite(
    ProgressSyncCredentials credentials, {
    required String familyId,
    required FamilyRole role,
    required Duration validFor,
  }) async {
    _requireConfigured();
    final code = generateFamilyInviteCode(_random);
    // هامش انحراف ساعة: قيد الخادم expires_at <= created_at + ٧
    // أيام بساعة الخادم، وساعة جهاز متقدمة ثوانيًا كانت تجعل
    // دعوة «٧ أيام» تُرفض دائمًا. نقص دقيقتين من العمر المعلن
    // أهون من دعوة لا تُنشأ أصلًا.
    final skewMargin = validFor > const Duration(minutes: 8)
        ? const Duration(minutes: 2)
        : validFor ~/ 4;
    final expiresAt = _clock().toUtc().add(validFor - skewMargin);
    final rows = await _sendRows(
      credentials,
      (client) => client.post(
        _endpoint('family_invites', {'select': _inviteColumns}),
        headers: _headers(credentials, prefer: 'return=representation'),
        body: jsonEncode({
          'family_id': familyId,
          'code_hash': familyInviteCodeHash(code),
          'role': role.name,
          'created_by': credentials.userId,
          'max_uses': 1,
          'expires_at': expiresAt.toIso8601String(),
        }),
      ),
    );
    if (rows.length != 1) throw _invalid();
    final invite = _parseInvite(rows.single);
    if (invite.familyId != familyId ||
        invite.role != role ||
        invite.createdBy != credentials.userId ||
        invite.maxUses != 1 ||
        invite.uses != 0) {
      throw _invalid();
    }
    return code;
  }

  @override
  Future<void> revokeInvite(
    ProgressSyncCredentials credentials, {
    required String inviteId,
  }) async {
    _requireConfigured();
    await _deleteOne(
      credentials,
      table: 'family_invites',
      idField: 'id',
      id: inviteId,
    );
  }

  @override
  Future<String> acceptInvite(
    ProgressSyncCredentials credentials, {
    required String code,
    String? displayName,
  }) async {
    _requireConfigured();
    final result = await _rpc(credentials, 'accept_family_invite', {
      'p_code': code,
      'p_display_name': displayName,
    });
    if (result is! String || !_uuidPattern.hasMatch(result)) {
      throw _invalid();
    }
    return result;
  }

  @override
  Future<void> grantConsent(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {
    _requireConfigured();
    await _rpc(credentials, 'grant_progress_consent', {
      'p_member_id': memberId,
      'p_consent_version': kFamilyConsentVersion,
    }, consentEndpoint: true);
  }

  @override
  Future<void> confirmConsent(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {
    _requireConfigured();
    await _rpc(credentials, 'confirm_progress_consent', {
      'p_member_id': memberId,
    }, consentEndpoint: true);
  }

  @override
  Future<bool> revokeConsent(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {
    _requireConfigured();
    final result = await _rpc(credentials, 'revoke_progress_consent', {
      'p_member_id': memberId,
    }, consentEndpoint: true);
    if (result is! bool) throw _invalid();
    return result;
  }

  @override
  Future<void> pushProgress(
    ProgressSyncCredentials credentials, {
    required String memberId,
    required MemberProgress progress,
  }) async {
    _requireConfigured();
    await _send(
      credentials,
      (client) => client.post(
        _endpoint('member_progress', {'on_conflict': 'member_id'}),
        headers: _headers(
          credentials,
          prefer: 'resolution=merge-duplicates,return=minimal',
        ),
        body: jsonEncode({
          'member_id': memberId,
          'memorized_ayahs': progress.memorizedAyahs,
          'wird_target_ayahs': progress.wirdTargetAyahs,
          'wird_done_ayahs': progress.wirdDoneAyahs,
          'points': progress.points,
          'client_updated_at': _clock().toUtc().toIso8601String(),
        }),
      ),
    );
  }

  @override
  Future<void> deleteProgress(
    ProgressSyncCredentials credentials, {
    required String memberId,
  }) async {
    _requireConfigured();
    await _deleteOne(
      credentials,
      table: 'member_progress',
      idField: 'member_id',
      id: memberId,
    );
  }

  // --- تحقق صارم من صفوف الخادم ---

  String _uuidField(Map<String, dynamic> row, String field) {
    final value = row[field];
    if (value is! String || !_uuidPattern.hasMatch(value)) {
      throw _invalid();
    }
    return value;
  }

  String? _uuidOrNullField(Map<String, dynamic> row, String field) {
    final value = row[field];
    if (value == null) return null;
    if (value is! String || !_uuidPattern.hasMatch(value)) {
      throw _invalid();
    }
    return value;
  }

  String _nameField(
    Map<String, dynamic> row,
    String field, {
    required int maxLength,
  }) {
    final value = row[field];
    if (value is! String || value.length > maxLength * 2) {
      throw _invalid();
    }
    final cleaned = sanitizeServerName(value, maxLength: maxLength);
    if (cleaned.isEmpty) throw _invalid();
    return cleaned;
  }

  DateTime _timestampField(Map<String, dynamic> row, String field) {
    final value = row[field];
    final parsed = value is String ? DateTime.tryParse(value) : null;
    if (parsed == null || parsed.year < 2020 || parsed.year > 2100) {
      throw _invalid();
    }
    return parsed;
  }

  DateTime? _timestampOrNullField(Map<String, dynamic> row, String field) {
    if (row[field] == null) return null;
    return _timestampField(row, field);
  }

  FamilyRole _roleField(Map<String, dynamic> row) {
    return switch (row['role']) {
      'guardian' => FamilyRole.guardian,
      'child' => FamilyRole.child,
      _ => throw _invalid(),
    };
  }

  ServerFamily _parseFamily(Map<String, dynamic> row) => ServerFamily(
    id: _uuidField(row, 'id'),
    name: _nameField(row, 'name', maxLength: kFamilyNameMaxLength),
    createdBy: _uuidOrNullField(row, 'created_by'),
    createdAt: _timestampField(row, 'created_at'),
    updatedAt: _timestampField(row, 'updated_at'),
  );

  ServerFamilyMember _parseMember(Map<String, dynamic> row, String userId) {
    final role = _roleField(row);
    final profileId = _uuidOrNullField(row, 'profile_id');
    final ageYears = row['age_years'];
    if (ageYears != null && (ageYears is! int || !isValidFamilyAge(ageYears))) {
      throw _invalid();
    }
    // قيد المخطط: ولي أمر بلا حساب مستحيل؛ وجوده خلل خادمي.
    if (role == FamilyRole.guardian && profileId == null) {
      throw _invalid();
    }
    return ServerFamilyMember(
      id: _uuidField(row, 'id'),
      familyId: _uuidField(row, 'family_id'),
      profileId: profileId,
      role: role,
      displayName: _nameField(
        row,
        'display_name',
        maxLength: kFamilyMemberNameMaxLength,
      ),
      ageYears: ageYears as int?,
      isMe: profileId == userId,
    );
  }

  MemberProgressSummary _parseProgress(Map<String, dynamic> row) {
    final memorized = row['memorized_ayahs'];
    final target = row['wird_target_ayahs'];
    final done = row['wird_done_ayahs'];
    final points = row['points'];
    if (memorized is! int || target is! int || done is! int || points is! int) {
      throw _invalid();
    }
    final MemberProgress progress;
    try {
      progress = MemberProgress(
        memorizedAyahs: memorized,
        wirdTargetAyahs: target,
        wirdDoneAyahs: done,
        points: points,
        updatedAt: _timestampField(row, 'updated_at'),
      );
    } on ArgumentError {
      throw _invalid();
    }
    return MemberProgressSummary(
      memberId: _uuidField(row, 'member_id'),
      progress: progress,
      updatedBy: _uuidOrNullField(row, 'updated_by'),
      clientUpdatedAt: _timestampOrNullField(row, 'client_updated_at'),
      updatedAt: _timestampField(row, 'updated_at'),
    );
  }

  ProgressConsent _parseConsent(Map<String, dynamic> row) {
    if (row['scope'] != kFamilyConsentScope) throw _invalid();
    final version = row['consent_version'];
    if (version is! int || version < 1 || version > 1000) {
      throw _invalid();
    }
    final grantedBy = _uuidField(row, 'granted_by');
    final confirmedBy = _uuidOrNullField(row, 'guardian_confirmed_by');
    final confirmedAt = _timestampOrNullField(row, 'guardian_confirmed_at');
    if ((confirmedBy == null) != (confirmedAt == null) ||
        confirmedBy == grantedBy) {
      throw _invalid();
    }
    return ProgressConsent(
      memberId: _uuidField(row, 'member_id'),
      consentVersion: version,
      grantedBy: grantedBy,
      grantedAt: _timestampField(row, 'granted_at'),
      guardianConfirmedBy: confirmedBy,
      guardianConfirmedAt: confirmedAt,
    );
  }

  FamilyInviteInfo _parseInvite(Map<String, dynamic> row) {
    final maxUses = row['max_uses'];
    final uses = row['uses'];
    if (maxUses is! int ||
        uses is! int ||
        maxUses < 1 ||
        maxUses > 10 ||
        uses < 0 ||
        uses > maxUses) {
      throw _invalid();
    }
    final createdAt = _timestampField(row, 'created_at');
    final expiresAt = _timestampField(row, 'expires_at');
    if (!expiresAt.isAfter(createdAt) ||
        expiresAt.isAfter(createdAt.add(const Duration(days: 7, minutes: 1)))) {
      throw _invalid();
    }
    return FamilyInviteInfo(
      id: _uuidField(row, 'id'),
      familyId: _uuidField(row, 'family_id'),
      role: _roleField(row),
      createdBy: _uuidField(row, 'created_by'),
      maxUses: maxUses,
      uses: uses,
      expiresAt: expiresAt,
      createdAt: createdAt,
    );
  }

  // --- نقل HTTP وتصنيف فشل ---

  static Iterable<List<String>> _chunks(
    List<String> ids, {
    int size = _idChunkSize,
  }) sync* {
    for (var i = 0; i < ids.length; i += size) {
      yield ids.sublist(i, i + size > ids.length ? ids.length : i + size);
    }
  }

  /// فحص وجود جدول الموافقة وحده (صف واحد كحد أقصى، بلا قراءة
  /// محتواه) حين لا أطفال مرئيين تُجلب موافقاتهم. غياب الجدول
  /// أو رفض صلاحيته = مشاركة معطّلة معلنة وإدارة العائلة
  /// تعمل؛ فشل نقل/معدل/مصادقة يفشل التحميل كله كغيره، فلا
  /// يُعلن تعذّر خادمي لم يثبت.
  Future<bool> _probeConsentAvailable(
    ProgressSyncCredentials credentials,
  ) async {
    try {
      await _sendRows(
        credentials,
        (client) => client.get(
          _endpoint('family_progress_consents', {
            'select': 'member_id',
            'limit': '1',
          }),
          headers: _headers(credentials),
        ),
        consentEndpoint: true,
      );
      return true;
    } on FamilySyncException catch (e) {
      // التعذّر المعلن لغياب الجدول/الدالة أو رفض صلاحيته فقط:
      // خطأ خادم (500) أو رد مشوّه كانا يتحولان «المشاركة غير
      // مفعّلة» فيُخفى عطل حقيقي خلف حالة متوقعة قبل migration.
      if (e.kind == FamilySyncErrorKind.consentUnavailable ||
          e.kind == FamilySyncErrorKind.forbidden) {
        return false;
      }
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> _fetchPaged(
    String table,
    ProgressSyncCredentials credentials, {
    required Map<String, String> query,
    required int maxRows,
    bool consentEndpoint = false,
  }) async {
    final rows = <Map<String, dynamic>>[];
    while (true) {
      final page = await _sendRows(
        credentials,
        (client) => client.get(
          _endpoint(table, {
            ...query,
            'limit': '$_pageSize',
            'offset': '${rows.length}',
          }),
          headers: _headers(credentials),
        ),
        consentEndpoint: consentEndpoint,
      );
      rows.addAll(page);
      if (rows.length > maxRows) throw _invalid();
      if (page.length < _pageSize) return rows;
    }
  }

  Future<List<Map<String, dynamic>>> _sendRows(
    ProgressSyncCredentials credentials,
    Future<http.Response> Function(http.Client client) run, {
    bool consentEndpoint = false,
  }) async {
    final response = await _send(
      credentials,
      run,
      consentEndpoint: consentEndpoint,
    );
    Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } catch (_) {
      decoded = null;
    }
    if (decoded is! List) throw _invalid();
    final rows = <Map<String, dynamic>>[];
    for (final entry in decoded) {
      if (entry is! Map<String, dynamic>) throw _invalid();
      rows.add(entry);
    }
    return rows;
  }

  Future<Object?> _rpc(
    ProgressSyncCredentials credentials,
    String function,
    Map<String, Object?> body, {
    bool consentEndpoint = false,
  }) async {
    final response = await _send(
      credentials,
      (client) => client.post(
        _endpoint('rpc/$function'),
        headers: _headers(credentials),
        body: jsonEncode(body),
      ),
      consentEndpoint: consentEndpoint,
    );
    if (response.body.trim().isEmpty) return null;
    try {
      return jsonDecode(response.body);
    } catch (_) {
      throw _invalid();
    }
  }

  /// إرسال واحد بمهلة وتصنيف فشل؛ لا يُعاد نص الخادم الخام أبدًا.
  Future<http.Response> _send(
    ProgressSyncCredentials credentials,
    Future<http.Response> Function(http.Client client) run, {
    bool consentEndpoint = false,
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
      throw const FamilySyncException(FamilySyncErrorKind.network);
    } on http.ClientException {
      throw const FamilySyncException(FamilySyncErrorKind.network);
    } catch (e) {
      if (e is FamilySyncException) rethrow;
      throw const FamilySyncException(FamilySyncErrorKind.network);
    }
    if (response.bodyBytes.length > _maxResponseBytes) throw _invalid();
    final status = response.statusCode;
    if (status >= 200 && status < 300) return response;
    throw FamilySyncException(
      _mapError(status, response.body, consentEndpoint: consentEndpoint),
    );
  }

  /// تصنيف خطأ PostgREST من الحالة ورمز/رسالة الخادم المعروفة
  /// فقط؛ الرسالة تُقرأ للتصنيف ولا تُعرض أبدًا.
  FamilySyncErrorKind _mapError(
    int status,
    String body, {
    required bool consentEndpoint,
  }) {
    var code = '';
    var message = '';
    if (body.length <= 65536) {
      try {
        final decoded = jsonDecode(body);
        if (decoded is Map<String, dynamic>) {
          code = '${decoded['code'] ?? ''}';
          message = '${decoded['message'] ?? ''}'.toLowerCase();
        }
      } catch (_) {
        // جسم غير JSON: التصنيف بالحالة وحدها.
      }
    }
    // جدول/دالة الموافقة غائبة (migration 5 غير مطبقة):
    // PostgREST يرد 404 برمز مخطط معروف. يُصنّف تعذّر موافقة
    // معلنًا يغلق مشاركة الأطفال، لا خطأ خادم عامًا.
    if (consentEndpoint &&
        (code == 'PGRST202' ||
            code == 'PGRST205' ||
            code == '42P01' ||
            code == '42883')) {
      return FamilySyncErrorKind.consentUnavailable;
    }
    final byMessage = switch (message) {
      _ when message.contains('invalid or expired invite') =>
        FamilySyncErrorKind.invalidInvite,
      _ when message.contains('already a member of this family') =>
        FamilySyncErrorKind.alreadyMember,
      _
          when message.contains(
            'progress sharing requires active guardian consent',
          ) =>
        FamilySyncErrorKind.consentRequired,
      _ when message.contains('consent not allowed') =>
        FamilySyncErrorKind.consentNotAllowed,
      _ when message.contains('invalid consent version') =>
        FamilySyncErrorKind.validation,
      _ when message.contains('points and wird target are set by a guardian') =>
        FamilySyncErrorKind.guardianControlledFields,
      _ when message.contains('guardian seat requires') =>
        FamilySyncErrorKind.validation,
      _ when message.contains('last guardian') =>
        FamilySyncErrorKind.lastGuardian,
      _ when message.contains('limit reached') =>
        FamilySyncErrorKind.limitReached,
      _ when message.contains('invalid family name') =>
        FamilySyncErrorKind.validation,
      _ when message.contains('not authenticated') =>
        FamilySyncErrorKind.unauthorized,
      _ when message.contains('profile not found') =>
        FamilySyncErrorKind.unauthorized,
      _ when message.contains('account not found') =>
        FamilySyncErrorKind.unauthorized,
      _
          when message.contains('requires an invite') ||
              message.contains('cannot move between') ||
              message.contains('cannot change') =>
        FamilySyncErrorKind.forbidden,
      _ => null,
    };
    if (byMessage != null) return byMessage;
    return switch (code) {
      '42501' => FamilySyncErrorKind.forbidden,
      '23505' => FamilySyncErrorKind.conflict,
      '23503' => FamilySyncErrorKind.notFound,
      '23514' || '22P02' => FamilySyncErrorKind.validation,
      _ => switch (status) {
        401 => FamilySyncErrorKind.unauthorized,
        403 => FamilySyncErrorKind.forbidden,
        404 => FamilySyncErrorKind.notFound,
        409 => FamilySyncErrorKind.conflict,
        429 => FamilySyncErrorKind.rateLimited,
        _ => FamilySyncErrorKind.server,
      },
    };
  }
}
