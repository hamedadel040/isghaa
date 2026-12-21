/// شاشة «حول / المصادر» لتطبيق «إصغاء».
///
/// الإسنادات هنا منقولة من ملفات المصدر في المشروع نفسها، لا من الذاكرة:
/// - نص القرآن: `assets/quran/SOURCE.md` (Tanzil، CC BY 3.0).
/// - الأذكار: `assets/adhkar/SOURCE.md` (OpenDua / حصن المسلم، CC BY 4.0).
/// - الحديث والتفسير والروايات والترجمتان والتجويد والمعرفة وخط
///   المصحف: ملف `SOURCE.md` في مجلد كلٍّ منها تحت `assets/`.
/// يتحقق `test/asset_attribution_test.dart` آليًا من أن كل أصل
/// مدمج موثق المصدر وأن إسناده مذكور هنا.
/// - مبادئ التطبيق (المجانية، حذف الصوت، AGPLv3): `README.md`.
/// والشعار الحالي مؤقت كما يدل اسم ملفه `assets/logo-temp.webp`.
library;

import 'package:material_ui/material_ui.dart';

import 'app_version.dart';
import 'legal.dart';
import 'i18n.dart';
import 'design_system.dart';

/// ألوان بسيطة للويدجت، تُبنى من Palette التطبيق عند الربط،
/// وإن لم تُمرَّر أُخذت من ثيم Material الحالي (نفس أسلوب مواقيت الصلاة).
class AboutPalette {
  const AboutPalette({
    required this.surface,
    required this.primary,
    required this.accent,
    required this.text,
    required this.muted,
  });

  final Color surface;
  final Color primary;
  final Color accent;
  final Color text;
  final Color muted;
}

/// صفحة حول/المصادر عربيًا RTL: إسنادات المحتوى وتراخيصه، وتنبيه
/// الذكاء الاصطناعي، وسياسة حذف الصوت، ومجانية التطبيق وترخيصه.
///
/// الربط: `const AboutPage()`، أو مرّر [palette] من Palette التطبيق.
class AboutPage extends StatelessWidget {
  const AboutPage({super.key, this.palette});

  final AboutPalette? palette;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final p =
        palette ??
        AboutPalette(
          surface: scheme.surface,
          primary: scheme.primary,
          accent: scheme.secondary,
          text: scheme.onSurface,
          muted: scheme.onSurfaceVariant,
        );

    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        appBar: AppBar(title: Text('حول / المصادر'.tr(context.language))),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(DsSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(
                  'إصغاء — نُصغي لتلاوتك'.tr(context.language),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: p.text,
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'تطبيق مجاني بالكامل لحفظ القرآن وتصحيح التلاوة بالذكاء الاصطناعي، بلا إعلانات وبلا اشتراكات وبلا حسابات إجبارية. التقدم يُخزَّن على جهاز المستخدم.'
                    .tr(context.language),
                textAlign: TextAlign.center,
                style: TextStyle(color: p.muted, fontSize: 14),
              ),
              const SizedBox(height: 6),
              // إصدار التطبيق الحقيقي (مرآة pubspec يحرسها
              // اختبار) لربط بلاغات الأعطال بإصدار معروف.
              Text(
                '${'إصدار التطبيق'.tr(context.language)} $kAppVersionLabel',
                textAlign: TextAlign.center,
                style: TextStyle(color: p.muted, fontSize: 13),
              ),
              const SizedBox(height: DsSpacing.lg),
              const LegalLinksCard(),
              const SizedBox(height: DsSpacing.md),
              _section(
                p,
                icon: Icons.volunteer_activism_outlined,
                title: 'مجاني للجميع'.tr(context.language),
                body: 'التطبيق مجاني بالكامل للمستخدم، بلا إعلانات وبلا اشتراكات. خط المصحف والتسجيلات والنموذج لكلٍّ منها شروط مصدرها وتُوثَّق منفصلة في صفحة المصادر. والشعار الحالي مؤقت وقابل للاستبدال.'
                    .tr(context.language),
              ),
              _section(
                p,
                icon: Icons.psychology_outlined,
                title: 'تنبيه الذكاء الاصطناعي'.tr(context.language),
                body: 'تصحيح التلاوة بنموذج Quran Muaalem الكبير على الخادم. الذكاء الاصطناعي مساعد قد يخطئ، وليس بديلًا عن شيخ أو معلم متقن مجاز؛ فاعرض تلاوتك على معلم مجاز للإجازة والضبط النهائي.'
                    .tr(context.language),
              ),
              _section(
                p,
                icon: Icons.delete_outline,
                title: 'الصوت والخصوصية'.tr(context.language),
                body: 'عند طلب التحليل يُرفع تسجيلك لخدمة التحليل، والباك إند الحالي يحذف نسخته المؤقتة بعد انتهاء المهمة؛ أما الملف على جهازك فيبقى حتى تحذفه بنفسك. التفاصيل والحدود الحالية في مسودة سياسة الخصوصية أعلاه.'
                    .tr(context.language),
              ),
              _section(
                p,
                expandable: true,
                icon: Icons.menu_book_outlined,
                title: 'مصدر نص القرآن — Tanzil'.tr(context.language),
                body: 'نص القرآن من مشروع Tanzil: النص العثماني إصدار 1.1 بخط مصحف المدينة (رواية حفص)، والبيانات الوصفية (أسماء السور وعدد الآيات والمكي/المدني وترتيب النزول وبدايات الأجزاء والصفحات) من ملف quran-data.xml إصدار 1.0.\nالمصدر: https://tanzil.net/download/\nالبيانات الوصفية: https://tanzil.net/res/text/metadata/quran-data.xml\nالترخيص: Creative Commons Attribution 3.0 (CC BY 3.0). شروطه: يجوز توزيع نسخ حرفية، ولا يجوز تغيير النص، ويجب ذكر المصدر (مشروع Tanzil) بوضوح مع رابط https://tanzil.net ليتتبع المستخدمون التحديثات، وإعادة إشعار حقوق النشر في الملفات التي تحتوي جزءًا معتبرًا من النص.'
                    .tr(context.language),
                quote:
                    'Tanzil Quran Text (Uthmani, Version 1.1)\n'
                    'Copyright (C) 2007-2026 Tanzil Project\n'
                    'License: Creative Commons Attribution 3.0',
              ),
              _section(
                p,
                expandable: true,
                icon: Icons.auto_stories_outlined,
                title: 'مصدر الأذكار — OpenDua / حصن المسلم'.tr(
                  context.language,
                ),
                body: 'الأذكار من مجموعة «حصن المسلم» لسعيد بن علي بن وهف القحطاني، عبر مجموعة بيانات OpenDua إصدار v0.0.5 من Ihsan Labs في Human Development Fund، نُزّلت من الـAPI الرسمي.\nالموقع: https://opendua.org\nصفحة المطوّرين والـAPI: https://opendua.org/developers\nالترخيص: CC BY 4.0 على النص التحريري والبيانات الوصفية وبنية مجموعة البيانات (https://opendua.org/licence/data وhttps://creativecommons.org/licenses/by/4.0/). وOpenDua لا تدّعي ملكية النصوص الدينية نفسها (قرآن/حديث/دعاء)، وتطلب نسبة المجموعة إلى حصن المسلم وإيراد نص الإسناد التالي مع أي إعادة استخدام. لم تُستخدم التسجيلات الصوتية ولا الترجمة الإنجليزية ولا النقحرة من المصدر.'
                    .tr(context.language),
                quote:
                    'OpenDua dataset v0.0.5 (https://opendua.org), by '
                    'Ihsan Labs at the Human Development Fund. Based on '
                    "Hisnul Muslim by Sa'id ibn Ali ibn Wahf "
                    'al-Qahtani. OpenDua editorial text, dataset '
                    'structure and the recitation by Muhammad Jumah are '
                    'licensed CC BY 4.0. OpenDua makes no ownership '
                    'claim over the underlying religious texts.',
              ),
              _section(
                p,
                expandable: true,
                icon: Icons.auto_stories_outlined,
                title: 'مصدر الأحاديث — hadith-api'.tr(context.language),
                body: 'الأربعون النووية والأربعون القدسية من مشروع fawazahmed0/hadith-api بترخيص The Unlicense (ملكية عامة)، منقولتان حرفيًا بإسنادهما كما نشرهما المصدر، والإسناد محفوظ أمانة علمية. المصدر: https://github.com/fawazahmed0/hadith-api (الفرع 1، طبعتا ara-nawawi وara-qudsi). يلزم مراجعة شرعية قبل الإطلاق.'
                    .tr(context.language),
              ),
              _section(
                p,
                expandable: true,
                icon: Icons.translate_outlined,
                title: 'مصدر التفسير — التفسير الميسر'.tr(context.language),
                body: 'التفسير الميسر، الناشر مجمع الملك فهد لطباعة المصحف الشريف، عبر QuranEnc.com إصدار 1.0.1، منقول حرفيًا بلا تعديل مع نسبة الناشر والمصدر وذكر الإصدار وفق شروط QuranEnc، ويُحدَّث وفق أحدث إصدار قبل كل إصدار للتطبيق. المصدر: https://quranenc.com/ar/browse/arabic_moyassar (المفتاح arabic_moyassar). نص التفسير يبقى بشروط مصدره ولا ينتقل إلى AGPL.'
                    .tr(context.language),
              ),
              _section(
                p,
                expandable: true,
                icon: Icons.menu_book_outlined,
                title: 'مصدر روايات ورش وقالون والدوري — مجمع الملك فهد'.tr(
                  context.language,
                ),
                body: 'نصوص روايات ورش وقالون عن نافع والدوري عن أبي عمرو وخطوطها من مجمع الملك فهد لطباعة المصحف الشريف (KFGQPC)، بيانات الرسم العثماني: ورش وقالون الإصدار 0.10 والدوري الإصدار 0.09، منقولة حرفيًا دون أي تعديل. شروط المجمع: الاستخدام والنسخ والتوزيع مجانًا، دون بيع النص أو الخط أو تعديلهما، مع الإسناد. تبقى بشروط المجمع ولا تنتقل إلى AGPL. القراءة بها يدوية، والتصحيح بالذكاء الاصطناعي لحفص فقط حاليًا.'
                    .tr(context.language),
              ),
              _section(
                p,
                expandable: true,
                icon: Icons.translate_outlined,
                title: 'مصدر ترجمات المعاني — QuranEnc.com'.tr(
                  context.language,
                ),
                body: 'الإنجليزية: English Translation - Rowwad Translation Center، ترجمة فريق مركز روّاد للترجمة بالتعاون مع مكتب الدعوة بالربوة وجمعية خدمة المحتوى الإسلامي باللغات وموقع IslamHouse.com، عبر QuranEnc.com إصدار 1.0.22. الإندونيسية: Indonesian Translation - Ministry of Religious Affairs، صادرة عن وزارة الشؤون الدينية الإندونيسية ومطوَّرة بإشراف مركز روّاد للترجمة، عبر QuranEnc.com إصدار 1.0.1. التركية: Turkish Translation - Rowwad Translation Center، ترجمة فريق مركز روّاد للترجمة بالتعاون مع جمعية الدعوة بالربوة وجمعية خدمة المحتوى الإسلامي باللغات وموقع IslamHouse.com، عبر QuranEnc.com إصدار 1.0.4. الأردية: Urdu Translation - Muhammad Junagarhi، ترجمة محمد إبراهيم جوناگڑھی مطوَّرة بإشراف مركز روّاد للترجمة، عبر QuranEnc.com إصدار 1.1.3. البنغالية: Bengali Translation - Rowwad Translation Center، ترجمة فريق مركز روّاد للترجمة بالتعاون مع جمعية الدعوة بالربوة وجمعية خدمة المحتوى الإسلامي باللغات وموقع IslamHouse.com، عبر QuranEnc.com إصدار 1.1.4. الفرنسية: French Translation - Rachid Maach، ترجمة Rashid Ma’ash كما في وصف صفحة المصدر، عبر QuranEnc.com إصدار 1.0.3. الإسبانية: Spanish Translation - Isa Garcia، ترجمة Muhammad Isa Garcia كما في وصف صفحة المصدر، عبر QuranEnc.com إصدار 1.0.2. الصينية: Chinese Translation - Muhammad Suleiman، ترجمة Muhammad Makeen بمراجعة Muhammad Sulaiman وخبراء لغة آخرين كما في وصف صفحة المصدر، عبر QuranEnc.com إصدار 1.0.8. اليابانية: Japanese Translation - Saeed Sato، ترجمة Saeed Sato مطوَّرة بإشراف مركز روّاد للترجمة كما في وصف صفحة المصدر، عبر QuranEnc.com إصدار 1.0.13. الروسية: Russian Translation - Rowwad Translation Center، ترجمة فريق مركز روّاد للترجمة بالتعاون مع جمعية الدعوة بالربوة وجمعية خدمة المحتوى الإسلامي باللغات وموقع IslamHouse.com كما في وصف صفحة المصدر، عبر QuranEnc.com إصدار 1.0.1. البرتغالية: Portuguese Translation - Helmi Nasr، ترجمة Dr. Helmi Nasr مطوَّرة بإشراف مركز روّاد للترجمة كما في وصف صفحة المصدر، عبر QuranEnc.com إصدار 1.4.1. كلها منقولة حرفيًا بحواشيها بلا تعديل مع نسبة الناشر والمصدر وذكر الإصدار وفق شروط QuranEnc، وتُحدَّث وفق أحدث إصدار قبل كل إصدار للتطبيق. نصوص الترجمات تبقى بشروط مصدرها ولا تنتقل إلى AGPL.'
                    .tr(context.language),
              ),
              _section(
                p,
                expandable: true,
                icon: Icons.library_books_outlined,
                title: 'مصدر المعرفة — السيرة والقصص والأسماء والأدعية'.tr(
                  context.language,
                ),
                body: 'السيرة النبوية: «السيرة النبوية وأخبار الخلفاء» لابن حبان عبر ويكي مصدر العربية، وقصص الأنبياء لابن كثير عبر ويكي مصدر العربية أيضًا، وكلاهما منسوخ تحت CC BY-SA 4.0 مع الإسناد والمشاركة بالمثل عند إعادة التوزيع. أسماء الله الحسنى: حزمة esmaulhusna_muslimbg بترخيص MIT، بالاسم العربي والمعنى الإنجليزي كما وردا في المصدر. الأدعية: أبواب حصن المسلم لسعيد بن علي بن وهف القحطاني عبر OpenDua dataset v0.0.5 بترخيص CC BY 4.0 على النص التحريري وبنية البيانات. الإسناد الكامل لكل قسم ظاهر داخل قسمه في التطبيق.'
                    .tr(context.language),
              ),
              _section(
                p,
                expandable: true,
                icon: Icons.font_download_outlined,
                title: 'مصدر خط المصحف — Amiri Quran'.tr(context.language),
                body: 'خط Amiri Quran إصدار 1.003 من خالد حسني / Alif Type، من الإصدار الرسمي لمشروع Amiri، بترخيص SIL Open Font License 1.1 (OFL-1.1) ونصه مدمج مع التطبيق. يُستخدم لنص الآيات فقط، ولا يخضع لترخيص AGPL الخاص بكود التطبيق، ولا يُباع منفردًا. وخط Noto Nastaliq Urdu إصدار 3.009 من مشروع Noto (The Noto Project Authors)، من إصداره الرسمي، بترخيص OFL-1.1 نفسه ونصه مدمج مع التطبيق، ويُستخدم لنص الترجمة الأردية فقط. وخط Noto Sans Bengali إصدار 3.011 من مشروع Noto أيضًا، من إصداره الرسمي، بترخيص OFL-1.1 نفسه ونصه مدمج مع التطبيق، ويُستخدم لنص الترجمة البنغالية فقط.'
                    .tr(context.language),
              ),
              _section(
                p,
                expandable: true,
                icon: Icons.record_voice_over_outlined,
                title: 'مصدر دروس التجويد'.tr(context.language),
                body: 'شرح تعليمي مختصر من إعداد التطبيق مستند إلى المقدمة الجزرية لابن الجزري وتحفة الأطفال للجمزوري، وهما متنان من الملك العام، وأمثلة الآيات من نص المصحف المحلي. الشرح والتمارين من عمل التطبيق بترخيص AGPL، وأمثلة الآيات من نص Tanzil العثماني بترخيص CC BY 3.0 مع الإسناد. لا يغني عن التلقي على معلم.'
                    .tr(context.language),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _section(
    AboutPalette p, {
    required IconData icon,
    required String title,
    required String body,
    String? quote,
    bool expandable = false,
  }) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SelectableText(
          body,
          style: TextStyle(color: p.text, fontSize: 14, height: 1.6),
        ),
        if (quote != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: p.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: SelectableText(
                quote,
                style: TextStyle(color: p.muted, fontSize: 12.5),
              ),
            ),
          ),
        ],
      ],
    );
    final heading = Row(
      children: [
        Icon(icon, color: p.primary, size: 20),
        const SizedBox(width: DsSpacing.sm),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: TextStyle(
                color: p.text,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ),
      ],
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: EdgeInsets.all(expandable ? 0 : 14),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(DsRadius.md),
        border: Border.all(color: p.accent.withValues(alpha: 0.35)),
      ),
      child: expandable
          ? Material(
              type: MaterialType.transparency,
              child: ExpansionTile(
                tilePadding: const EdgeInsets.symmetric(horizontal: 14),
                childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                title: heading,
                children: [content],
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                heading,
                const SizedBox(height: DsSpacing.sm),
                content,
              ],
            ),
    );
  }
}
