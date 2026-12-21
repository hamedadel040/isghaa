/// صفحة «الزكاة والميراث» في «إصغاء».
///
/// - حاسبة زكاة مال بسيطة محلية تمامًا: المال والنصاب وسعر جرام
///   الذهب يدخلها المستخدم بنفسه؛ لا أسعار جاهزة ولا إنترنت ولا حفظ.
/// - حدودها معلنة في الواجهة نفسها: تقدير مساعد لا فتوى، وأنواع مال
///   كالتجارة والديون لها أحكام لا تشملها، مع تنبيه لمراجعة عالم.
/// - قسم ميراث توثيقي فقط: يشرح تعقيده الشرعي ولماذا لا توجد حاسبة
///   غير مراجعة، وقائمة ما يلزم لمراجعته شرعيًا وتقنيًا. لا مدخلات
///   ولا نتائج ميراث هنا.
///
/// الربط من درج «المجمع»: `const ZakatPage()`، أو مرّر [palette]
/// مبنية من Palette التطبيق كما في صفحتَي «العائلة» و«الأطفال».
library;

import 'package:material_ui/material_ui.dart';

import 'zakat.dart';
import 'i18n.dart';

/// ألوان بسيطة تُبنى من Palette التطبيق عند الربط، وإلا من ثيم
/// Material الحالي (نفس أسلوب صفحتَي «العائلة» و«الأطفال»).
class ZakatPalette {
  const ZakatPalette({
    required this.background,
    required this.surface,
    required this.primary,
    required this.accent,
    required this.text,
    required this.muted,
  });

  final Color background;
  final Color surface;
  final Color primary;
  final Color accent;
  final Color text;
  final Color muted;
}

enum _NisabMode { directAmount, goldPrice }

class ZakatPage extends StatefulWidget {
  const ZakatPage({super.key, this.palette});

  final ZakatPalette? palette;

  @override
  State<ZakatPage> createState() => _ZakatPageState();
}

class _ZakatPageState extends State<ZakatPage> {
  final _wealthController = TextEditingController();
  final _nisabController = TextEditingController();
  final _goldPriceController = TextEditingController();
  final _gramsController = TextEditingController(
    text: formatAmount(defaultNisabGoldGrams),
  );
  final _currencyController = TextEditingController();

  _NisabMode _mode = _NisabMode.directAmount;

  /// رسالة الخطأ دالةَ ترجمة تُقيَّم عند العرض حتى تتبع لغة
  /// الواجهة إن بُدّلت والصفحة حية في درج المجمع، وتبقى النصوص
  /// العربية ملفوفة بـ.tr فيراها حارس تغطية الترجمة.
  String Function(AppLanguage)? _error;
  ZakatResult? _result;

  /// لغة آخر عرض: قواعد قراءة الأرقام تختلف بها (الإندونيسية
  /// «100.000» مئة ألف والعربية مئة)، فنتيجة محسوبة قبل تبديل
  /// اللغة لا تصف ما تقرأه الحقول بعده والصفحة حية في الدرج.
  AppLanguage? _language;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = context.language;
    if (_language != null && _language != language) {
      // الخطأ يتبع اللغة عمدًا (دالة ترجمة) فيبقى؛ النتيجة وحدها
      // تُسقط حتى يعيد المستخدم الحساب بقواعد اللغة الجديدة.
      _result = null;
    }
    _language = language;
  }

  @override
  void dispose() {
    _wealthController.dispose();
    _nisabController.dispose();
    _goldPriceController.dispose();
    _gramsController.dispose();
    _currencyController.dispose();
    super.dispose();
  }

  ZakatPalette _palette(BuildContext context) {
    final provided = widget.palette;
    if (provided != null) return provided;
    final scheme = Theme.of(context).colorScheme;
    return ZakatPalette(
      background: scheme.surface,
      surface: scheme.surfaceContainerLowest,
      primary: scheme.primary,
      accent: scheme.secondary,
      text: scheme.onSurface,
      muted: scheme.onSurfaceVariant,
    );
  }

  void _calculate() {
    // الإندونيسية تكتب «100.000» مئة ألف (النقطة فاصل آلاف)؛
    // قراءتها بالوضع الافتراضي تصغّر المبلغ ألف مرة بصمت.
    final dotThousands = context.language == AppLanguage.id;
    final wealth = parseAmount(
      _wealthController.text,
      dotThousands: dotThousands,
    );
    if (wealth == null) {
      setState(() {
        _error = (language) =>
            'أدخل مبلغ المال المدّخر رقمًا صحيحًا.'.tr(language);
        _result = null;
      });
      return;
    }
    if (wealth < 0) {
      setState(() {
        _error = (language) =>
            'المال لا يكون سالبًا؛ راجع المبلغ المدخل.'.tr(language);
        _result = null;
      });
      return;
    }

    final double nisab;
    if (_mode == _NisabMode.directAmount) {
      final entered = parseAmount(
        _nisabController.text,
        dotThousands: dotThousands,
      );
      if (entered == null || entered <= 0) {
        setState(() {
          _error = (language) =>
              'أدخل مبلغ النصاب بعملة مالك، أكبر من صفر.'.tr(language);
          _result = null;
        });
        return;
      }
      nisab = entered;
    } else {
      final price = parseAmount(
        _goldPriceController.text,
        dotThousands: dotThousands,
      );
      final grams = parseAmount(
        _gramsController.text,
        dotThousands: dotThousands,
      );
      if (price == null || price <= 0) {
        setState(() {
          _error = (language) =>
              'أدخل سعر جرام الذهب اليوم بعملتك بنفسك؛ التطبيق لا يجلب أسعارًا.'
                  .tr(language);
          _result = null;
        });
        return;
      }
      if (grams == null || grams <= 0) {
        setState(() {
          _error = (language) =>
              'أدخل عدد جرامات النصاب أكبر من صفر، أو اتركه كما هو.'.tr(
                language,
              );
          _result = null;
        });
        return;
      }
      try {
        nisab = nisabFromGoldPrice(goldPricePerGram: price, grams: grams);
      } on ArgumentError {
        setState(() {
          _error = (language) =>
              'سعر الجرام أو الجرامات خارج النطاق القابل للحساب؛ راجعهما.'.tr(
                language,
              );
          _result = null;
        });
        return;
      }
    }

    try {
      final result = calculateZakat(wealth: wealth, nisab: nisab);
      setState(() {
        _error = null;
        _result = result;
      });
    } on ArgumentError {
      setState(() {
        _error = (language) =>
            'الأرقام المدخلة خارج النطاق القابل للحساب؛ راجعها.'.tr(language);
        _result = null;
      });
    }
  }

  String get _currency {
    final entered = _currencyController.text.trim();
    return entered.isEmpty ? '' : ' $entered';
  }

  /// أي تعديل في المدخلات يُسقط النتيجة والخطأ السابقين حتى لا
  /// تُعرض نتيجة محسوبة من أرقام لم تعد في الحقول.
  void _clearStaleResult() {
    if (_result == null && _error == null) return;
    setState(() {
      _result = null;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = _palette(context);
    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        backgroundColor: p.background,
        appBar: AppBar(
          backgroundColor: p.background,
          foregroundColor: p.text,
          elevation: 0,
          title: Text('الزكاة والميراث'.tr(context.language)),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            _noticeCard(p),
            const SizedBox(height: 14),
            _calculatorCard(p),
            const SizedBox(height: 14),
            _limitationsCard(p),
            const SizedBox(height: 22),
            _inheritanceSection(p),
          ],
        ),
      ),
    );
  }

  Widget _card(ZakatPalette p, {required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: p.muted.withValues(alpha: 0.25)),
      ),
      child: child,
    );
  }

  Widget _sectionTitle(ZakatPalette p, String title, IconData icon) {
    return Row(
      children: [
        Icon(icon, color: p.accent, size: 26),
        const SizedBox(width: 10),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: p.text,
              ),
            ),
          ),
        ),
      ],
    );
  }

  // تنبيه «ليست فتوى» ظاهر دائمًا قبل الحاسبة لكن مضغوط:
  // سطر أيقونة ونص، لا بطاقة عنوان تسبق الفعل الرئيسي.
  Widget _noticeCard(ZakatPalette p) {
    return _card(
      p,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, color: p.accent, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'هذه حاسبة تقدير مساعدة لزكاة مال نقدي بسيط، وليست فتوى. أموال كعروض التجارة والديون والذهب والأسهم لها أحكام وتفاصيل لا تشملها. راجع عالمًا موثوقًا يعرف حالك قبل إخراج زكاتك، خاصة عند الشك.'
                  .tr(context.language),
              style: TextStyle(color: p.text, height: 1.6),
            ),
          ),
        ],
      ),
    );
  }

  Widget _amountField(
    ZakatPalette p, {
    required Key key,
    required TextEditingController controller,
    required String label,
    String? hint,
    String? helper,
  }) {
    return TextField(
      key: key,
      controller: controller,
      onChanged: (_) => _clearStaleResult(),
      keyboardType: const TextInputType.numberWithOptions(
        decimal: true,
        signed: true,
      ),
      inputFormatters: [
        // المسافات غير القابلة للكسر/الضيقة فواصل آلاف عند
        // اللصق من بنك/جدول؛ حذفها هنا كان يلصق الأرقام
        // («12 34» بمسافة ضيقة تصير 1234) قبل أن يراها المحلّل.
        // رفض لا حذف: حذف حرف من لصق «1e5» كان يحوّله «15»
        // صامتًا بدل رفضه كما يرفضه parseAmount نفسه.
        RejectDisallowedInputFormatter(
          RegExp('[0-9٠-٩۰-۹.,٫٬\\- \u00A0\u202F\u2009]'),
        ),
      ],
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.right,
      textInputAction: TextInputAction.next,
      style: TextStyle(color: p.text),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        helperText: helper,
        helperMaxLines: 2,
        labelStyle: TextStyle(color: p.muted),
        hintStyle: TextStyle(color: p.muted),
        helperStyle: TextStyle(color: p.muted),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }

  Widget _calculatorCard(ZakatPalette p) {
    return _card(
      p,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(
            p,
            'حاسبة زكاة المال (تقدير بسيط)'.tr(context.language),
            Icons.calculate_outlined,
          ),
          const SizedBox(height: 6),
          Text(
            'كل المدخلات محلية على جهازك: لا تُحفظ ولا تُرسل، ولا يوجد سعر ذهب جاهز في التطبيق.'
                .tr(context.language),
            style: TextStyle(color: p.muted, height: 1.6),
          ),
          const SizedBox(height: 14),
          _amountField(
            p,
            key: const ValueKey('zakat-wealth-field'),
            controller: _wealthController,
            label: 'المال النقدي المدّخر'.tr(context.language),
            hint: 'مثال: 100000'.tr(context.language),
            helper: 'النقد المدّخر فقط؛ لا تضف بضائع تجارة أو ديونًا هنا.'.tr(
              context.language,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('zakat-currency-field'),
            controller: _currencyController,
            onChanged: (_) => _clearStaleResult(),
            textDirection: context.language.textDirection,
            style: TextStyle(color: p.text),
            decoration: InputDecoration(
              labelText: 'العملة (اختياري، للعرض فقط)'.tr(context.language),
              hintText: 'مثال: جنيه'.tr(context.language),
              labelStyle: TextStyle(color: p.muted),
              hintStyle: TextStyle(color: p.muted),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'النصاب: كيف تريد ضبطه؟'.tr(context.language),
            style: TextStyle(fontWeight: FontWeight.w700, color: p.text),
          ),
          const SizedBox(height: 8),
          SegmentedButton<_NisabMode>(
            segments: [
              ButtonSegment(
                value: _NisabMode.directAmount,
                label: Text('مبلغ مباشر'.tr(context.language)),
                icon: Icon(Icons.payments_outlined),
              ),
              ButtonSegment(
                value: _NisabMode.goldPrice,
                label: Text('بسعر الذهب'.tr(context.language)),
                icon: Icon(Icons.circle_outlined),
              ),
            ],
            selected: {_mode},
            style: const ButtonStyle(
              minimumSize: WidgetStatePropertyAll(Size(0, 48)),
            ),
            onSelectionChanged: (selection) {
              setState(() {
                _mode = selection.single;
                _error = null;
                _result = null;
              });
            },
          ),
          const SizedBox(height: 12),
          if (_mode == _NisabMode.directAmount)
            _amountField(
              p,
              key: const ValueKey('zakat-nisab-field'),
              controller: _nisabController,
              label: 'مبلغ النصاب بعملتك'.tr(context.language),
              hint: 'كما يفتيك عالم تثق به'.tr(context.language),
              helper: 'قابل للضبط بالكامل؛ التطبيق لا يفرض مبلغًا.'.tr(
                context.language,
              ),
            )
          else ...[
            _amountField(
              p,
              key: const ValueKey('zakat-gold-price-field'),
              controller: _goldPriceController,
              label: 'سعر جرام الذهب بعملتك (تدخله أنت)'.tr(context.language),
              hint: 'سعر اليوم من مصدر تثق به'.tr(context.language),
              helper: 'لا سعر جاهز ولا اتصال بالإنترنت؛ الرقم منك محليًا.'.tr(
                context.language,
              ),
            ),
            const SizedBox(height: 12),
            _amountField(
              p,
              key: const ValueKey('zakat-grams-field'),
              controller: _gramsController,
              label: 'جرامات النصاب (قابلة للضبط)'.tr(context.language),
              helper:
                  'الافتراضي {0} جرامًا وهو الشائع، ولك تغييره أو مراجعة عالم.'
                      .trf(context.language, [
                        _localizedAmount(defaultNisabGoldGrams),
                      ]),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const ValueKey('zakat-calculate-button'),
              onPressed: _calculate,
              style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
              icon: const Icon(Icons.calculate_outlined),
              label: Text('احسب التقدير (٢٫٥٪)'.tr(context.language)),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.error_outline,
                    size: 20,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _error!(context.language),
                      key: const ValueKey('zakat-error'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                        height: 1.6,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (_result != null) ...[
            const SizedBox(height: 14),
            _resultBox(p, _result!),
          ],
        ],
      ),
    );
  }

  /// مبلغ معروض بأرقام لغة الواجهة وفواصلها (terminology §6/§9):
  /// العربية مشرقية بفاصل آلاف «٬» وعشرية «٫»، والإندونيسية نقطة
  /// للآلاف وفاصلة عشرية، والإنجليزية كما [formatAmount]. تمرير
  /// نص [formatAmount] حرفيًا إلى trf كان يسرّب أرقامًا غربية
  /// وفواصل إنجليزية إلى نتيجتَي العربية والإندونيسية.
  String _localizedAmount(double value) {
    final formatted = formatAmount(value);
    return switch (context.language) {
      AppLanguage.ar => context.language.digits(formatted.replaceAll(',', '٬')),
      AppLanguage.id =>
        formatted
            .replaceAll(',', '\u0001')
            .replaceAll('.', ',')
            .replaceAll('\u0001', '.'),
      AppLanguage.en => formatted,
    };
  }

  Widget _resultBox(ZakatPalette p, ZakatResult result) {
    final currency = _currency;
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const ValueKey('zakat-result'),
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: p.primary.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.primary.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (result.reachesNisab) ...[
              Text(
                'بلغ مالك النصاب الذي ضبطتَه في هذا التقدير البسيط وحده؛ وهذا ليس حكمًا بوجوب الزكاة عليك.'
                    .tr(context.language),
                style: TextStyle(fontWeight: FontWeight.w800, color: p.text),
              ),
              const SizedBox(height: 8),
              Text(
                'الزكاة التقديرية (٢٫٥٪ من {0}{1}): {2}{3}'.trf(
                  context.language,
                  [
                    _localizedAmount(result.wealth),
                    currency,
                    _localizedAmount(result.zakatDue),
                    currency,
                  ],
                ),
                style: TextStyle(fontSize: 17, color: p.text, height: 1.6),
              ),
              const SizedBox(height: 8),
              Text(
                'المال: {0}{1} — النصاب المضبوط: {2}{3}'.trf(context.language, [
                  _localizedAmount(result.wealth),
                  currency,
                  _localizedAmount(result.nisab),
                  currency,
                ]),
                style: TextStyle(color: p.text, height: 1.6),
              ),
            ] else ...[
              Text(
                'مالك دون النصاب في هذا التقدير البسيط، فلا زكاة فيه بهذا الحساب وحده.'
                    .tr(context.language),
                style: TextStyle(fontWeight: FontWeight.w800, color: p.text),
              ),
              const SizedBox(height: 8),
              Text(
                'المال: {0}{1} — النصاب المضبوط: {2}{3}'.trf(context.language, [
                  _localizedAmount(result.wealth),
                  currency,
                  _localizedAmount(result.nisab),
                  currency,
                ]),
                style: TextStyle(color: p.text, height: 1.6),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              'تذكير: تقدير مساعد لا فتوى؛ تحقق من حولان الحول وأنواع مالك الأخرى، وراجع عالمًا موثوقًا.'
                  .tr(context.language),
              style: TextStyle(color: p.muted, height: 1.6),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bulletList(ZakatPalette p, List<String> items) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 7),
                  child: Icon(Icons.circle, size: 7, color: p.accent),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    item.tr(context.language),
                    style: TextStyle(color: p.text, height: 1.65),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  // الحدود التفصيلية مطوية: التنبيه المختصر أعلاه والنتيجة
  // يقولان «ليست فتوى»، والتفصيل لمن يفتحه.
  Widget _limitationsCard(ZakatPalette p) {
    return _card(
      p,
      child: Material(
        type: MaterialType.transparency,
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(top: 4),
          title: _sectionTitle(
            p,
            'حدود هذه الحاسبة'.tr(context.language),
            Icons.rule_outlined,
          ),
          children: [_bulletList(p, zakatLimitations)],
        ),
      ),
    );
  }

  Widget _inheritanceSection(ZakatPalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card(
          p,
          child: Material(
            type: MaterialType.transparency,
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(top: 4),
              title: _sectionTitle(
                p,
                'الميراث: لماذا لا توجد حاسبة؟'.tr(context.language),
                Icons.balance_outlined,
              ),
              children: [
                Text(
                  'لا توجد حاسبة ميراث في التطبيق حتى الآن، وهذا قرار مقصود: لن نقدّم حسابًا شرعيًا غير مراجع قد يظلم وارثًا. هذا القسم توثيق وشفافية فقط، بلا مدخلات ولا نتائج، وقسمة أي تركة حقيقية تُعرض على عالم أو جهة مختصة.'
                      .tr(context.language),
                  key: const ValueKey('inheritance-no-calculator'),
                  style: TextStyle(color: p.text, height: 1.7),
                ),
                const SizedBox(height: 14),
                Text(
                  'تعقيده الشرعي باختصار:'.tr(context.language),
                  style: TextStyle(fontWeight: FontWeight.w800, color: p.text),
                ),
                const SizedBox(height: 10),
                _bulletList(p, inheritanceComplexity),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        _card(
          p,
          child: Material(
            type: MaterialType.transparency,
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(top: 4),
              title: _sectionTitle(
                p,
                'ما يلزم قبل بناء حاسبة ميراث'.tr(context.language),
                Icons.fact_check_outlined,
              ),
              children: [
                Text(
                  'مراجعة شرعية:'.tr(context.language),
                  style: TextStyle(fontWeight: FontWeight.w800, color: p.text),
                ),
                const SizedBox(height: 10),
                _bulletList(p, inheritanceShariaReviewChecklist),
                const SizedBox(height: 8),
                Text(
                  'مراجعة تقنية:'.tr(context.language),
                  style: TextStyle(fontWeight: FontWeight.w800, color: p.text),
                ),
                const SizedBox(height: 10),
                _bulletList(p, inheritanceTechnicalReviewChecklist),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
