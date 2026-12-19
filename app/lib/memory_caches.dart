// SPDX-License-Identifier: AGPL-3.0-or-later
/// إخلاء الكاشات القابلة لإعادة البناء عند ضغط ذاكرة النظام.
///
/// كل قسم يزوره المستخدم يترك نسخته المحللة في كاش ثابت ليعيد
/// الفتح فورًا: المصحف ومشتقات بحثه، التفسير، المعرفة ونصوص
/// بحثها المطبّعة، فهرس البحث الموحّد (أكبر محتجِز منفرد:
/// نصوص مطبّعة لكل المصادر وفهرس مقلوب)، فهرس المتشابهات،
/// ورواية/ترجمة واحدة على الأكثر (محدودان أصلًا بواحدة).
/// مجموعها بعد زيارة كل الأقسام عشرات الميغابايتات من النصوص
/// والمؤشرات، بينما كلها قابلة لإعادة التحليل من الـassets
/// المدمجة بلا شبكة وبلا فقد أي حالة مستخدم.
///
/// عند إشارة ضغط الذاكرة من النظام (`didHaveMemoryPressure`)
/// تُسقط المراجع الثابتة فقط: الصفحات المفتوحة تحتفظ بمراجعها
/// وتعمل كما هي، وإعادة فتح قسم مُخلى تعيد تحميله كسولًا.
/// فهرس السور الصغير (نحو 13KB) وحالة المستخدم المحلية لا
/// يُمسان: الأول لشاشة البدء، والثانية ليست كاشًا أصلًا.
library;

import 'adhkar.dart';
import 'hadith.dart';
import 'knowledge.dart';
import 'mutashabihat.dart';
import 'quran_data.dart';
import 'riwayat.dart';
import 'tafsir.dart';
import 'tajweed.dart';
import 'translation.dart';
import 'unified_search.dart';

/// يُخلي كل الكاشات الثابتة القابلة لإعادة البناء من الـassets.
/// آمن في أي لحظة: لا حالة مستخدم هنا، ولا صفحة مفتوحة تتأثر.
void releaseReconstructibleCaches() {
  // الأكبر أولًا حتى يتحرر أثقلها لو قُتلت العملية أثناء الإخلاء.
  UnifiedSearchIndex.releaseCache();
  KnowledgeData.releaseCache();
  TafsirData.releaseCache();
  TranslationData.releaseCache();
  RiwayaData.releaseCache();
  MutashabihatIndex.releaseCache();
  QuranData.releaseCache();
  HadithData.releaseCache();
  AdhkarData.releaseCache();
  TajweedData.releaseCache();
}
