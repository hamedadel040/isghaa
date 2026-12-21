import 'package:material_ui/material_ui.dart';

import 'content_packs.dart';
import 'content_packs_page.dart';
import 'onboarding.dart';
import 'pack_content.dart';
import 'riwayat.dart';
import 'session_tip.dart';
import 'settings.dart'
    show MushafTextSettings, SettingsStore, SharedPrefsSettingsStore;
import 'i18n.dart';
import 'design_system.dart';

/// صفحة قراءة يدوية برواية ورش أو قالون أو الدوري: اختيار الرواية
/// والسورة، وعرض آياتها بخط المجمع الخاص بها مع سطر الإسناد دائمًا.
///
/// قراءة يدوية فقط: لا تصحيح ذكي هنا (التصحيح لحفص فقط)، وتنبيه
/// صريح بذلك في الصفحة حتى لا يظن القارئ أن قراءته ستُصحَّح.
/// النصوص غير مضمّنة: غياب حزمة الرواية بوابة «نزّلها أولًا»
/// بحجمها وزر تنزيلها، ورقائق الروايات ظاهرة للتبديل، وحفص
/// المضمّن يعمل دون اتصال دائمًا. مرّر [dataLoader] للاختبار.
class RiwayatPage extends StatefulWidget {
  const RiwayatPage({
    super.key,
    this.initialRiwaya,
    this.initialSurah = 1,
    this.dataLoader,
    this.packManager,
    this.settingsStore,
  });

  /// رواية البداية الصريحة؛ عند غيابها تُستخدم رواية الإعداد
  /// الاختياري المحفوظة إن كانت من روايات القراءة اليدوية،
  /// وإلا ورش. التصحيح الذكي لحفص فقط في كل الأحوال.
  final Riwaya? initialRiwaya;
  final int initialSurah;
  final Future<RiwayaData> Function(Riwaya riwaya)? dataLoader;

  /// مدير حزم لبوابة «نزّلها أولًا» (اختبارات)؛ الافتراضي
  /// المدير الإنتاجي المشترك.
  final ContentPackManager? packManager;

  /// مخزن إعدادات نص المصحف (حجم الخط وتباعده) كما في قارئ
  /// حفص؛ قابل للحقن للاختبار.
  final SettingsStore? settingsStore;

  @override
  State<RiwayatPage> createState() => _RiwayatPageState();
}

class _RiwayatPageState extends State<RiwayatPage> {
  late Riwaya _riwaya = widget.initialRiwaya ?? Riwaya.warsh;
  late int _surah = widget.initialSurah.clamp(1, 114);
  late Future<RiwayaData> _future = _load();
  bool _riwayaTouched = false;

  /// حجم خط المصحف وتباعده من إعدادات المستخدم كما في قارئ
  /// حفص (الخط نفسه خط الرواية دائمًا)؛ الافتراضي يعمل فورًا.
  MushafTextSettings _text = MushafTextSettings();

  @override
  void initState() {
    super.initState();
    (widget.settingsStore ?? const SharedPrefsSettingsStore())
        .load()
        .then((settings) {
          if (mounted) setState(() => _text = settings.mushafText);
        })
        .catchError((Object _) {});
    if (widget.initialRiwaya == null) {
      const SharedPrefsOnboardingStore()
          .loadProfile()
          .then((profile) {
            final manual = profile?.riwaya.manualRiwaya;
            if (!mounted || _riwayaTouched || manual == null) return;
            if (manual != _riwaya) _selectRiwaya(manual);
          })
          .catchError((Object _) {});
    }
  }

  @override
  void didUpdateWidget(RiwayatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialSurah != oldWidget.initialSurah) {
      _surah = widget.initialSurah.clamp(1, 114);
    }
    final initial = widget.initialRiwaya;
    if (initial != null &&
        initial != oldWidget.initialRiwaya &&
        initial != _riwaya) {
      _selectRiwaya(initial);
    }
  }

  Future<RiwayaData> _load() =>
      widget.dataLoader?.call(_riwaya) ?? RiwayaData.load(_riwaya);

  void _selectRiwaya(Riwaya riwaya) {
    _riwayaTouched = true;
    if (riwaya == _riwaya) return;
    setState(() {
      _riwaya = riwaya;
      _future = _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('الروايات — قراءة يدوية'.tr(context.language)),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Wrap(
              spacing: DsSpacing.sm,
              // عند خط كبير تلتف الرقائق لسطر ثانٍ؛ بلا تباعد
              // رأسي تلتصق أهداف اللمس ببعضها.
              runSpacing: DsSpacing.sm,
              children: [
                for (final riwaya in Riwaya.values)
                  ChoiceChip(
                    label: Text(riwaya.labelForCode(context.language.code)),
                    selected: _riwaya == riwaya,
                    onSelected: (_) => _selectRiwaya(riwaya),
                  ),
              ],
            ),
          ),
          // تنبيه الصدق الضروري (حفص فقط للتصحيح) في كارت
          // جلسة يختفي بدل فقرة ثابتة قبل النص في كل زيارة.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: SessionTipCard(
              id: 'riwayat-manual',
              text: 'قراءة يدوية بالرواية المختارة (ورش، قالون، الدوري). التصحيح بالذكاء الاصطناعي متاح لرواية حفص فقط حاليًا، حتى لا تُخطَّأ قراءة صحيحة برواية أخرى.'
                  .tr(context.language),
            ),
          ),
          Expanded(
            child: FutureBuilder<RiwayaData>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  final error = snapshot.error;
                  if (error is PackRequiredException) {
                    return PackRequiredView(
                      packId: error.packId,
                      manager: widget.packManager,
                      onRetry: () => setState(() {
                        _future = _load();
                      }),
                    );
                  }
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'تعذّر تحميل نص الرواية من الجهاز.'.tr(
                            context.language,
                          ),
                        ),
                        const SizedBox(height: DsSpacing.md),
                        FilledButton(
                          onPressed: () => setState(() {
                            _future = _load();
                          }),
                          child: Text(context.strings.commonRetry),
                        ),
                      ],
                    ),
                  );
                }
                final data = snapshot.data;
                // FutureBuilder يحتفظ بنتيجة الرواية السابقة أثناء
                // تحميل الجديدة: عرضها هنا كان يقدّم نص الرواية
                // القديمة باسم المختارة وخطها. لا يُعرض إلا نص
                // الرواية المختارة نفسها.
                if (data == null || data.riwaya != _riwaya) {
                  return const Center(child: CircularProgressIndicator());
                }
                final surah = data.surah(_surah)!;
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: DsSpacing.lg,
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            icon: Icon(context.language.backChevron),
                            tooltip: 'السورة السابقة'.tr(context.language),
                            onPressed: _surah > 1
                                ? () => setState(() => _surah--)
                                : null,
                          ),
                          Expanded(
                            child: DropdownButton<int>(
                              value: _surah,
                              isExpanded: true,
                              underline: const SizedBox.shrink(),
                              items: [
                                for (final s in data.surahs)
                                  DropdownMenuItem(
                                    value: s.number,
                                    child: Text(
                                      '{0}. {1} ({2} آية)'.trf(
                                        context.language,
                                        [
                                          s.number,
                                          context.language.surahName(
                                            s.number,
                                            s.nameAr.trim(),
                                            s.nameEn.trim(),
                                          ),
                                          s.ayahCount,
                                        ],
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (value) {
                                if (value != null) {
                                  setState(() => _surah = value);
                                }
                              },
                            ),
                          ),
                          IconButton(
                            icon: Icon(context.language.forwardChevron),
                            tooltip: 'السورة التالية'.tr(context.language),
                            onPressed: _surah < 114
                                ? () => setState(() => _surah++)
                                : null,
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView.builder(
                        // Reset scroll when surah/riwaya changes instead of
                        // landing mid-surah at the previous offset.
                        key: ValueKey('${_riwaya.name}-$_surah'),
                        padding: const EdgeInsets.all(DsSpacing.lg),
                        itemCount: surah.ayahCount,
                        itemBuilder: (context, index) => Padding(
                          padding: EdgeInsets.only(bottom: _text.ayahSpacing),
                          child: Text(
                            surah.verses[index],
                            textDirection: TextDirection.rtl,
                            style: TextStyle(
                              fontFamily: _riwaya.fontFamily,
                              fontSize: _text.fontSize,
                              height: _text.lineHeight,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      child: Text(
                        data.source.attribution,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
