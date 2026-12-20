// SPDX-License-Identifier: AGPL-3.0-or-later
// ربط نتائج تسميع AI بخطة الحفظ المتكيفة (hifz_plan.dart).
//
// النتيجة لا تؤثر في الحمل إلا إن كانت مؤكدة بما يكفي، بقواعد
// محافظة غير متماثلة رحيمة:
// - التجريبي (fake) لا يؤثر أبدًا، ولو بدا متقنًا أو متعثرًا.
// - غير حفص لا يؤثر أبدًا (التصحيح الذكي لحفص فقط أصلًا).
// - اكتمال التلاوة غير معروف (باك إند أقدم بلا ملخص v3، أو
//   تغطية مجهولة/منخفضة = تلاوة جزئية على الأرجح): لا أثر،
//   فلا يُحسب صمت/نقص إتقانًا ولا تعثرًا.
// - التعثر لا يُستنتج إلا من أخطاء مؤكدة الإسناد وحدها (حد أدنى
//   صلب): الأخطاء غير المؤكدة لا تخفف الحمل أبدًا، فلا لوم على
//   شكّ النموذج. إن بلغت المؤكدة وحدها عتبة التعثر فالنتيجة
//   متعثرة مهما زادت غير المؤكدة فوقها.
// - الإتقان/النجاح لا يُستنتجان إلا بلا أي خطأ غير مؤكد وتغطية
//   عالية: شكّ واحد يمنع الزيادة، فيبقى الحمل كما هو.
// - المنطقة الوسطى (أخطاء مؤكدة قليلة لا هي إتقان ولا تعثر)
//   بلا أثر: لا ضجيج يحرّك الحمل.
// - نطاق قصير جدًا (كلمات مرجعية قليلة) بلا أثر: عيّنة لا تكفي.
//
// العتبات إرشادية محافظة نسبة لكلمات النطاق المرجعية، لا حكم
// شرعي ولا درجة: أثرها الوحيد صوت واحد في تكييف الحمل ضمن
// سقف/أرضية اختيار المستخدم، ولا تمسّ المراجعة ولا التقدم.
import 'analysis_client.dart';
import 'hifz_plan.dart';

/// لماذا لم تؤثر نتيجة AI في الخطة، أو أنها أثرت — لرسالة رحيمة
/// واضحة للمستخدم بدل صمت مربك.
enum AiPlanFeedback {
  /// سُجّلت إشارة مؤكدة في الخطة (قد تعدّل الحمل إن تكررت).
  recorded,

  /// نتيجة تجريبية من نموذج وهمي: لا أثر أبدًا.
  experimentalIgnored,

  /// غير مؤكدة/جزئية/قصيرة/وسطى: لا أثر، والحمل كما هو.
  uncertainIgnored,

  /// لا خطة حفظ بعد، أو التكييف متوقف، أو يوم راحة، أو إشارة
  /// اليوم/النتيجة نفسها مسجلة: لا أثر جديد.
  notRecorded,
}

/// أدنى تغطية لاعتبار التلاوة مكتملة بما يكفي لأي استنتاج.
const double kAiSignalMinCoverage = 0.8;

/// تغطية الإتقان/النجاح أعلى: الزيادة لا تُبنى على تلاوة ناقصة.
const double kAiSignalMasteryCoverage = 0.9;

/// أدنى كلمات مرجعية لعيّنة تكفي لاستنتاج.
const int kAiSignalMinReferenceWords = 10;

/// اشتقاق إشارة خطة من مهمة تحليل مكتملة، أو null إن لم تكن
/// مؤكدة بما يكفي (انظر قواعد الملف). [date] يوم وصول النتيجة.
HifzAiSignal? aiSignalFromJob(AnalysisJob job, {required DateTime date}) {
  final report = job.report;
  final request = job.request;
  if (job.status != AnalysisJobStatus.succeeded ||
      report == null ||
      request == null ||
      job.jobId.isEmpty) {
    return null;
  }
  // حفص فقط، والتجريبي لا يؤثر أبدًا (تقريرًا أو خطأً واحدًا).
  if (request.riwaya != 'hafs' ||
      report.isExperimental ||
      report.errors.any((e) => e.isExperimental)) {
    return null;
  }
  final summary = report.summary;
  // بلا ملخص v3 اكتمال التلاوة مجهول؛ والمجهول غير مؤكد.
  if (summary == null) return null;
  // الملخص يجب أن يطابق النطاق المطلوب والأخطاء المرسلة فعلًا؛
  // تناقض = بيانات لا يُبنى عليها قرار.
  if (summary.rangeAyahCount != request.ayahEnd - request.ayahStart + 1 ||
      summary.totalErrors != report.errors.length) {
    return null;
  }
  // عدّادات الملخص تُراجع ضد وسوم الأخطاء نفسها: خطأ غير موسوم
  // صراحة بأنه مؤكد (uncertain غائب/true) لا يُحسب مؤكدًا هنا
  // ولو قال الملخص غير ذلك.
  final certainFromErrors = report.errors.where((e) => e.isCertain).length;
  // غير المؤكد أيضًا: ملخص يقول صفرًا وأخطاؤه تحمل غير مؤكد
  // كان يمرّ فيُستنتج إتقان/نجاح رغم شكّ قائم، خلاف قاعدة
  // «شكّ واحد يمنع الزيادة» أعلاه.
  if (certainFromErrors != summary.certainErrors ||
      summary.uncertainErrors != report.errors.length - certainFromErrors) {
    return null;
  }

  final coverage = summary.coverageRatio;
  final words = summary.referenceWordCount;
  if (coverage == null ||
      coverage < kAiSignalMinCoverage ||
      words == null ||
      words < kAiSignalMinReferenceWords) {
    return null;
  }

  final certain = summary.certainErrors;
  final uncertain = summary.uncertainErrors;
  // عتبة تعثر: أخطاء مؤكدة كثيفة نسبة للكلمات (٨٪ فأكثر، وبحد
  // أدنى ٣ حتى لا يحرّك خطآن في نطاق قصير شيئًا).
  final struggledThreshold = words * 0.08 > 3 ? words * 0.08 : 3.0;
  final ReviewOutcome? outcome;
  if (certain >= struggledThreshold) {
    outcome = ReviewOutcome.struggled;
  } else if (uncertain > 0 || coverage < kAiSignalMasteryCoverage) {
    // شكّ أو نقص: لا إتقان ولا نجاح يُستنتج، والتعثر لم يثبت
    // بالمؤكد وحده، فلا أثر.
    outcome = null;
  } else if (certain == 0) {
    outcome = ReviewOutcome.mastered;
  } else if (certain <= (words * 0.02 > 1 ? words * 0.02 : 1.0)) {
    outcome = ReviewOutcome.passed;
  } else {
    outcome = null; // منطقة وسطى: لا ضجيج يحرّك الحمل.
  }
  if (outcome == null) return null;
  return HifzAiSignal(date: date, outcome: outcome, jobId: job.jobId);
}

/// تطبيق نتيجة AI على خطة (إن وجدت) وإرجاع الخطة الجديدة وسبب
/// الأثر/عدمه لرسالة المستخدم. الخطة نفسها ترجع عند عدم الأثر.
(HifzPlan?, AiPlanFeedback) applyAiJobToPlan(
  HifzPlan? plan,
  AnalysisJob job, {
  required DateTime date,
}) {
  if (job.isExperimental) return (plan, AiPlanFeedback.experimentalIgnored);
  // تاريخ الإشارة يوم اكتمال التحليل خادميًا إن عُرف، لا يوم
  // استئناف المتابعة لاحقًا، فلا تُحتسب نتيجة قديمة كأنها اليوم.
  // لكن ساعة الخادم الشاذة لا تُبنى عليها جدولة: اكتمال مستقبلي
  // (بعد يوم الوصول) يُثبَّت على يوم الوصول، فلا يُؤرَّخ تعديل
  // في المستقبل يجمّد فترة التهدئة ولا يقصّ إشارات سابقة عند
  // تنظيف التسعين يومًا. واكتمال أقدم من نافذة التكييف كلها
  // (١٤ يومًا) نتيجة بائتة: لا تحرّك حمل اليوم بأدلة مضت
  // نافذتها ولا بتعديل مؤرخ رجعيًا يلغي التهدئة.
  final arrivalDay = DateTime.utc(date.year, date.month, date.day);
  // طابع الاكتمال خادمي بـUTC عادة: يومه هو يومه المحلي عند
  // المستخدم لا يوم UTC، وإلا أُرّخت تلاوة بعد منتصف الليل
  // محليًا بيوم أمس فاصطدمت بصوت أمس أو أفلتت من صوت اليوم.
  final finished = job.finishedAt?.toLocal();
  final finishedDay = finished == null
      ? null
      : DateTime.utc(finished.year, finished.month, finished.day);
  if (finishedDay != null &&
      finishedDay.isBefore(arrivalDay.subtract(const Duration(days: 13)))) {
    return (plan, AiPlanFeedback.notRecorded);
  }
  final signalDate = finishedDay == null || finishedDay.isAfter(arrivalDay)
      ? date
      : finished!;
  final signal = aiSignalFromJob(job, date: signalDate);
  if (signal == null) return (plan, AiPlanFeedback.uncertainIgnored);
  if (plan == null) return (null, AiPlanFeedback.notRecorded);
  final updated = plan.recordAiSignal(signal);
  return identical(updated, plan)
      ? (plan, AiPlanFeedback.notRecorded)
      : (updated, AiPlanFeedback.recorded);
}
