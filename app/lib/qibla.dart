/// القبلة المحلية لتطبيق «إصغاء» — حساب اتجاه الكعبة على الجهاز بالكامل،
/// بدون إنترنت وبدون أي حزم خارجية.
///
/// الحساب: اتجاه الدائرة العظمى الابتدائي (initial great-circle bearing)
/// من إحداثيات المستخدم إلى الكعبة، وهو الاتجاه المعتمد في تطبيقات القبلة.
/// الزاوية بالدرجات من الشمال الحقيقي باتجاه عقارب الساعة (0 شمال،
/// 90 شرق، 180 جنوب، 270 غرب). المسافة تقريبية بصيغة هافرساين على كرة
/// نصف قطرها 6371 كم، فهي للإرشاد لا للقياس الدقيق.
///
/// الحساسات: لا توجد حزمة حساسات في المشروع بعد، لذلك الاتجاه الحالي
/// للجهاز (heading) يأتي عبر المنفذ المجرد [CompassPort] فقط؛ يركّب
/// المنسّق حزمة بوصلة لاحقًا بتنفيذ هذا المنفذ دون تغيير الويدجت.
/// عند غياب الحساس يعمل [FixedCompassPort] (أو بلا منفذ أصلًا) فيعرض
/// الويدجت الاتجاه المحسوب على بوصلة ثابتة شمالها لأعلى، مع تنبيه واضح
/// وخيار إدخال اتجاه الهاتف يدويًا إن عرفه المستخدم من بوصلة أخرى.
///
/// تنبيه منهجي: أغلب حساسات الهواتف تقيس الشمال المغناطيسي لا الحقيقي،
/// والفرق بينهما (الانحراف المغناطيسي) يختلف بالمكان وقد يبلغ درجات؛
/// على تنفيذ المنفذ المستقبلي تصحيحه إن أمكن، والواجهة تنبّه لذلك.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'i18n.dart';
import 'design_system.dart';

/// إحداثيات الكعبة المشرفة التقريبية (مكة المكرمة).
const double kaabaLatitude = 21.4225;
const double kaabaLongitude = 39.8262;

/// إحداثيات القاهرة الافتراضية، نفس المستخدمة في مواقيت الصلاة حتى يُربط
/// موقع الجهاز الحقيقي.
const double defaultQiblaLatitude = 30.0444;
const double defaultQiblaLongitude = 31.2357;

const double _earthRadiusKm = 6371;

/// نتيجة حساب القبلة لمكان واحد.
class QiblaResult {
  const QiblaResult({
    required this.bearingDegrees,
    required this.distanceKm,
    this.isBearingUndefined = false,
  });

  /// اتجاه القبلة بالدرجات من الشمال الحقيقي، في المجال [0, 360).
  final double bearingDegrees;

  /// المسافة التقريبية إلى الكعبة بالكيلومترات (دائرة عظمى).
  final double distanceKm;

  /// الاتجاه بالعربية (شمال/شمال شرق/شرق...).
  String get cardinalArabic => cardinalDirectionArabic(bearingDegrees);

  /// لا اتجاه ذا معنى: عند الكعبة نفسها (أي اتجاه حولها)، أو عند
  /// نقطة مقابلتها تمامًا على الكرة (كل الاتجاهات دوائر عظمى تمر
  /// بالكعبة)، أو عند القطبين (خط الطول نفسه اختياري هناك).
  /// [bearingDegrees] عندها قيمة شكلية لا تُعرض كاتجاه.
  final bool isBearingUndefined;
}

void _validateCoordinates(double latitude, double longitude) {
  // isFinite أولًا: مقارنات NaN كلها false فكان يمرّ وينتج اتجاه NaN.
  if (!latitude.isFinite || latitude < -90 || latitude > 90) {
    throw ArgumentError.value(latitude, 'latitude', 'يجب أن يكون بين -90 و90');
  }
  if (!longitude.isFinite || longitude < -180 || longitude > 180) {
    throw ArgumentError.value(
      longitude,
      'longitude',
      'يجب أن يكون بين -180 و180',
    );
  }
}

/// اتجاه القبلة بالدرجات من الشمال الحقيقي باتجاه عقارب الساعة،
/// في المجال [0, 360). عند الكعبة نفسها يعيد 0 (لا اتجاه ذا معنى).
double qiblaBearingDegrees({
  required double latitude,
  required double longitude,
}) {
  _validateCoordinates(latitude, longitude);
  final lat1 = _rad(latitude);
  final lat2 = _rad(kaabaLatitude);
  final deltaLon = _rad(kaabaLongitude - longitude);
  final y = math.sin(deltaLon) * math.cos(lat2);
  final x =
      math.cos(lat1) * math.sin(lat2) -
      math.sin(lat1) * math.cos(lat2) * math.cos(deltaLon);
  if (y == 0 && x == 0) return 0;
  return _normalizeDegrees(_deg(math.atan2(y, x)));
}

/// المسافة التقريبية إلى الكعبة بالكيلومترات (هافرساين).
double qiblaDistanceKm({required double latitude, required double longitude}) {
  _validateCoordinates(latitude, longitude);
  final deltaLat = _rad(kaabaLatitude - latitude);
  final deltaLon = _rad(kaabaLongitude - longitude);
  final a =
      math.pow(math.sin(deltaLat / 2), 2) +
      math.cos(_rad(latitude)) *
          math.cos(_rad(kaabaLatitude)) *
          math.pow(math.sin(deltaLon / 2), 2);
  return 2 * _earthRadiusKm * math.asin(math.sqrt(a.clamp(0.0, 1.0)));
}

/// الاتجاه والمسافة معًا، مع علم «لا اتجاه ذا معنى» عند الكعبة
/// ونقطة مقابلتها والقطبين (انظر [QiblaResult.isBearingUndefined]).
QiblaResult calculateQibla({
  required double latitude,
  required double longitude,
}) {
  final distance = qiblaDistanceKm(latitude: latitude, longitude: longitude);
  // أقصى مسافة على الكرة π×6371 ≈ 20015 كم (نقطة المقابلة).
  final undefined =
      distance < 0.5 ||
      distance > math.pi * _earthRadiusKm - 0.5 ||
      latitude.abs() >= 90;
  return QiblaResult(
    bearingDegrees: qiblaBearingDegrees(
      latitude: latitude,
      longitude: longitude,
    ),
    distanceKm: distance,
    isBearingUndefined: undefined,
  );
}

const List<String> _cardinalsArabic = [
  'شمال',
  'شمال شرق',
  'شرق',
  'جنوب شرق',
  'جنوب',
  'جنوب غرب',
  'غرب',
  'شمال غرب',
];

/// اسم الاتجاه بالعربية لأقرب جهة من الجهات الثماني.
String cardinalDirectionArabic(double bearingDegrees) {
  if (!bearingDegrees.isFinite) {
    throw ArgumentError.value(
      bearingDegrees,
      'bearingDegrees',
      'يجب أن يكون رقمًا منتهيًا',
    );
  }
  final index = ((_normalizeDegrees(bearingDegrees) + 22.5) ~/ 45) % 8;
  return _cardinalsArabic[index];
}

/// الدرجة المعروضة مقربة لعدد صحيح داخل [0, 360): اتجاه 359.7°
/// يُعرض 0° لا 360° (الشمال)، فلا درجة خارج المجال في الواجهة.
int roundedBearingDegrees(double bearingDegrees) {
  if (!bearingDegrees.isFinite) {
    throw ArgumentError.value(
      bearingDegrees,
      'bearingDegrees',
      'يجب أن يكون رقمًا منتهيًا',
    );
  }
  return _normalizeDegrees(bearingDegrees).round() % 360;
}

/// الفرق الموقّع من [headingDegrees] إلى [bearingDegrees] في المجال
/// (-180, 180]: موجب يعني القبلة يمين اتجاه الجهاز الحالي، وسالب يساره.
double signedTurnToQibla({
  required double headingDegrees,
  required double bearingDegrees,
}) {
  if (!headingDegrees.isFinite || !bearingDegrees.isFinite) {
    throw ArgumentError('اتجاه غير منتهٍ (NaN/لانهاية) لا معنى له');
  }
  var diff = _normalizeDegrees(bearingDegrees - headingDegrees);
  if (diff > 180) diff -= 360;
  return diff;
}

double _rad(double deg) => deg * math.pi / 180;
double _deg(double rad) => rad * 180 / math.pi;
double _normalizeDegrees(double deg) => deg - 360 * (deg / 360).floor();

/// منفذ بوصلة الجهاز المجرد.
///
/// يبثّ [headingStream] اتجاه أعلى الجهاز بالدرجات من الشمال باتجاه
/// عقارب الساعة في المجال [0, 360)، أو null عند غياب الحساس/تعذّر
/// القراءة. التنفيذ المستقبلي بحزمة حساسات يصحّح الانحراف المغناطيسي
/// إن استطاع ليقترب من الشمال الحقيقي الذي حُسبت عليه القبلة.
abstract interface class CompassPort {
  Stream<double?> get headingStream;
}

/// تنفيذ ثابت: قيمة واحدة لا تتغير، أو null بمعنى «لا حساس».
/// هذا هو البديل الحالي حتى تُركَّب حزمة حساسات.
class FixedCompassPort implements CompassPort {
  const FixedCompassPort([this.headingDegrees]);

  /// الاتجاه الثابت بالدرجات، أو null عند غياب الحساس.
  final double? headingDegrees;

  @override
  Stream<double?> get headingStream => Stream<double?>.value(
    // قراءة NaN/لانهاية من حساس معطوب = لا حساس، لا بوصلة NaN.
    headingDegrees == null || !headingDegrees!.isFinite
        ? null
        : _normalizeDegrees(headingDegrees!),
  );
}

/// تنفيذ يدوي: يضبط المستدعي الاتجاه بنفسه (مثلًا من بوصلة خارجية)
/// فيتحدث الويدجت فورًا. مفيد أيضًا في الاختبارات.
class ManualCompassPort implements CompassPort {
  ManualCompassPort([double? initialHeading])
    : _heading = initialHeading == null || !initialHeading.isFinite
          ? null
          : _normalizeDegrees(initialHeading);

  final StreamController<double?> _controller =
      StreamController<double?>.broadcast();
  double? _heading;

  double? get headingDegrees => _heading;

  void setHeading(double? headingDegrees) {
    _heading = headingDegrees == null || !headingDegrees.isFinite
        ? null
        : _normalizeDegrees(headingDegrees);
    // بعد dispose لا مستمعين؛ add على controller مغلق كان يرمي
    // StateError في وجه من يحرّك المنزلق بعد إغلاق الصفحة.
    if (!_controller.isClosed) _controller.add(_heading);
  }

  @override
  Stream<double?> get headingStream {
    // الاشتراك في الـbroadcast قبل بث القيمة الحالية، لا بعده:
    // صيغة async* (yield ثم yield*) كانت تفقد تحديثًا يقع أثناء
    // تسليم القيمة الأولى (مثل setHeading من داخل المستمع
    // نفسه)، فيبقى المعروض على الاتجاه القديم حتى حركة تالية
    // رغم أن headingDegrees تغيّر فعلًا.
    late StreamController<double?> controller;
    StreamSubscription<double?>? subscription;
    controller = StreamController<double?>(
      onListen: () {
        subscription = _controller.stream.listen(
          controller.add,
          onError: controller.addError,
          onDone: controller.close,
        );
        controller.add(_heading);
      },
      onCancel: () => subscription?.cancel(),
    );
    return controller.stream;
  }

  Future<void> dispose() => _controller.close();
}

/// ألوان بسيطة للويدجت، تُبنى من Palette التطبيق عند الربط،
/// وإن لم تُمرَّر أُخذت من ثيم Material الحالي (نفس أسلوب مواقيت الصلاة).
class QiblaPalette {
  const QiblaPalette({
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

/// صفحة القبلة عربيًا RTL: الدرجة والجهة والمسافة التقريبية وبوصلة
/// مرسومة تدور حسب heading الحساس إن توفر عبر [compassPort]، وإلا ثابتة
/// شمالها لأعلى مع تنبيه واضح وإدخال يدوي اختياري لاتجاه الهاتف.
///
/// الربط الافتراضي (القاهرة، بلا حساس بعد):
/// ```dart
/// const QiblaPage()
/// ```
/// ولاحقًا بحزمة حساسات: `QiblaPage(compassPort: SensorCompassPort())`
/// حيث `SensorCompassPort` تنفيذ المنسّق لـ[CompassPort].
class QiblaPage extends StatefulWidget {
  const QiblaPage({
    super.key,
    this.latitude = defaultQiblaLatitude,
    this.longitude = defaultQiblaLongitude,
    this.locationName = 'القاهرة (افتراضيًا حتى يُربط الموقع)',
    this.compassPort,
    this.palette,
  });

  final double latitude;
  final double longitude;
  final String? locationName;

  /// null = لا حساس؛ يعرض الويدجت الاتجاه المحسوب فقط على بوصلة ثابتة.
  final CompassPort? compassPort;
  final QiblaPalette? palette;

  @override
  State<QiblaPage> createState() => _QiblaPageState();
}

class _QiblaPageState extends State<QiblaPage> {
  /// اتجاه يدوي اختياري عند غياب الحساس؛ null حتى يحرّك المستخدم المنزلق.
  double? _manualHeading;

  /// Stream البوصلة مخزَّن لا يُقرأ في كل build: منفذ يعيد stream
  /// جديدًا عند كل قراءة ([FixedCompassPort]/[ManualCompassPort])
  /// كان يجعل StreamBuilder يعيد الاشتراك في كل إطار، فيبثّ القيمة
  /// فيعيد البناء فيعيد الاشتراك... حلقة إعادة بناء لا تستقر وتأكل
  /// المعالج ما دامت الصفحة مفتوحة بحساس.
  Stream<double?>? _headingStream;

  @override
  void initState() {
    super.initState();
    _headingStream = widget.compassPort?.headingStream;
  }

  @override
  void didUpdateWidget(QiblaPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.compassPort, oldWidget.compassPort)) {
      _headingStream = widget.compassPort?.headingStream;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final palette =
        widget.palette ??
        QiblaPalette(
          surface: scheme.surface,
          primary: scheme.primary,
          accent: scheme.secondary,
          text: scheme.onSurface,
          muted: scheme.onSurfaceVariant,
        );
    final QiblaResult result;
    try {
      result = calculateQibla(
        latitude: widget.latitude,
        longitude: widget.longitude,
      );
    } on ArgumentError {
      return Directionality(
        textDirection: context.language.textDirection,
        child: Scaffold(
          appBar: AppBar(title: Text('القبلة'.tr(context.language))),
          body: Padding(
            padding: const EdgeInsets.all(DsSpacing.lg),
            child: Text(
              'تعذّر حساب القبلة: الإحداثيات غير صالحة. اختر مدينة أو صحّح خطي العرض والطول.'
                  .tr(context.language),
              style: TextStyle(color: palette.text, fontSize: 15),
            ),
          ),
        ),
      );
    }

    return Directionality(
      textDirection: context.language.textDirection,
      child: Scaffold(
        appBar: AppBar(title: Text('القبلة'.tr(context.language))),
        body: StreamBuilder<double?>(
          stream: _headingStream,
          builder: (context, snapshot) {
            // حساس يبث NaN/لانهاية يُعامل كغياب حساس لا كاتجاه.
            // وخطأ في التيار بعد قراءة صالحة: AsyncSnapshot يحتفظ
            // بآخر قيمة مع الخطأ، فبلا فحص hasError تبقى البوصلة
            // مجمّدة على اتجاه قديم كأنه حيّ.
            final rawHeading = snapshot.hasError ? null : snapshot.data;
            final sensorHeading = rawHeading != null && rawHeading.isFinite
                ? rawHeading
                : null;
            final heading = sensorHeading ?? _manualHeading;
            return SingleChildScrollView(
              padding: const EdgeInsets.all(DsSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.locationName != null)
                    Text(
                      // الافتراضية العربية («القاهرة (افتراضيًا...)»)
                      // تُترجم؛ تسمية محلية جاهزة من المنسّق تمر كما
                      // هي (لا مدخل لها في جداول الترجمة).
                      widget.locationName!.tr(context.language),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: palette.muted, fontSize: 14),
                    ),
                  const SizedBox(height: DsSpacing.sm),
                  Text(
                    result.isBearingUndefined
                        ? 'أنت عند الكعبة أو نقطة مقابلتها أو أحد القطبين، فلا اتجاه واحدًا ذا معنى هنا.'
                              .tr(context.language)
                        : 'اتجاه القبلة: {0}° ({1})'.trf(context.language, [
                            roundedBearingDegrees(result.bearingDegrees),
                            result.cardinalArabic.tr(context.language),
                          ]),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: DsSpacing.xs),
                  Text(
                    'المسافة التقريبية إلى الكعبة: {0} كم'.trf(
                      context.language,
                      [result.distanceKm.round()],
                    ),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: palette.muted, fontSize: 15),
                  ),
                  const SizedBox(height: DsSpacing.xl),
                  Center(
                    child: SizedBox(
                      width: 280,
                      height: 280,
                      child: CustomPaint(
                        painter: _CompassPainter(
                          bearingDegrees: result.bearingDegrees,
                          showBearing: !result.isBearingUndefined,
                          headingDegrees: heading,
                          palette: palette,
                          language: context.language,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: DsSpacing.lg),
                  _statusCard(palette, result, sensorHeading, heading),
                  if (sensorHeading == null) ...[
                    const SizedBox(height: DsSpacing.lg),
                    Text(
                      'اتجاه أعلى الهاتف يدويًا (إن عرفته من بوصلة أخرى): {0}°'
                          .trf(context.language, [
                            (_manualHeading ?? 0).round(),
                          ]),
                      style: TextStyle(color: palette.text, fontSize: 14),
                    ),
                    Semantics(
                      label: 'اتجاه أعلى الهاتف يدويًا'.tr(context.language),
                      child: Slider(
                        value: _manualHeading ?? 0,
                        min: 0,
                        max: 359,
                        divisions: 359,
                        label:
                            '${context.language.digits((_manualHeading ?? 0).round())}°',
                        onChanged: (value) =>
                            setState(() => _manualHeading = value),
                      ),
                    ),
                  ],
                  const SizedBox(height: DsSpacing.md),
                  Text(
                    'الحساب محلي على الجهاز باتجاه الدائرة العظمى إلى الكعبة، والدرجة من الشمال الحقيقي باتجاه عقارب الساعة. حساسات الهواتف تقيس الشمال المغناطيسي وقد تتأثر بالمعدن والمغناطيس القريب، فابعد الهاتف عنهما وعايِر البوصلة عند الحاجة.'
                        .tr(context.language),
                    style: TextStyle(color: palette.muted, fontSize: 13),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _statusCard(
    QiblaPalette palette,
    QiblaResult result,
    double? sensorHeading,
    double? heading,
  ) {
    final String message;
    final IconData icon;
    if (result.isBearingUndefined) {
      icon = Icons.explore_outlined;
      message = 'لا اتجاه قبلة واحدًا يُحسب من هذا الموضع تحديدًا؛ ابتعد قليلًا عن النقطة نفسها وسيظهر الاتجاه.'
          .tr(context.language);
    } else if (heading == null) {
      icon = Icons.explore_off_outlined;
      message = 'لا يتوفر حساس بوصلة حاليًا، فالبوصلة ثابتة وشمالها لأعلى. وجّه أعلى الهاتف نحو الشمال ثم أدره {0}° باتجاه عقارب الساعة ({1})، أو أدخل اتجاه الهاتف يدويًا بالأسفل.'
          .trf(context.language, [
            roundedBearingDegrees(result.bearingDegrees),
            result.cardinalArabic.tr(context.language),
          ]);
    } else {
      final turn = signedTurnToQibla(
        headingDegrees: heading,
        bearingDegrees: result.bearingDegrees,
      );
      final source = sensorHeading != null
          ? 'حساس البوصلة'.tr(context.language)
          : 'الإدخال اليدوي'.tr(context.language);
      if (turn.abs() <= 5) {
        icon = Icons.check_circle_outline;
        message = 'أنت متجه نحو القبلة تقريبًا (حسب {0}).'.trf(
          context.language,
          [source],
        );
      } else {
        icon = Icons.explore_outlined;
        message = 'أدر الهاتف {0} بمقدار {1}° حتى تتجه نحو القبلة (حسب {2}).'
            .trf(context.language, [
              turn > 0
                  ? 'يمينًا'.tr(context.language)
                  : 'يسارًا'.tr(context.language),
              turn.abs().round(),
              source,
            ]);
      }
    }
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.md,
        vertical: 10,
      ),
      decoration: BoxDecoration(
        color: palette.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(DsRadius.sm),
        border: Border.all(color: palette.accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(icon, color: palette.primary, size: 20),
          const SizedBox(width: DsSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: palette.text, fontSize: 14),
            ),
          ),
        ],
      ),
    );
  }
}

/// رسم البوصلة: قرص بجهات وتدريج، وسهم/مكعب نحو القبلة. عند توفر
/// [headingDegrees] يدور القرص عكسه فيبقى أعلى الشاشة هو اتجاه الجهاز،
/// وبدونه يبقى الشمال لأعلى والسهم عند درجة القبلة نفسها.
class _CompassPainter extends CustomPainter {
  const _CompassPainter({
    required this.bearingDegrees,
    required this.showBearing,
    required this.headingDegrees,
    required this.palette,
    required this.language,
  });

  final double bearingDegrees;

  /// false عند الكعبة/مقابلتها/القطبين: لا سهم لاتجاه شكلي
  /// يناقض نص «لا اتجاه ذا معنى» فوق البوصلة.
  final bool showBearing;
  final double? headingDegrees;
  final QiblaPalette palette;
  final AppLanguage language;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 24;
    final heading = headingDegrees ?? 0;

    // قرص البوصلة.
    canvas.drawCircle(center, radius, Paint()..color = palette.surface);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = palette.accent.withValues(alpha: 0.6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    // التدريج والجهات، مدوَّرة بعكس اتجاه الجهاز.
    for (var deg = 0; deg < 360; deg += 15) {
      final angle = _rad(deg - heading - 90);
      final major = deg % 90 == 0;
      final outer = center + Offset(math.cos(angle), math.sin(angle)) * radius;
      final inner =
          center +
          Offset(math.cos(angle), math.sin(angle)) *
              (radius - (major ? 14 : 8));
      canvas.drawLine(
        inner,
        outer,
        Paint()
          ..color = major ? palette.primary : palette.muted
          ..strokeWidth = major ? 2.5 : 1.2,
      );
    }
    const labels = {0: 'شمال', 90: 'شرق', 180: 'جنوب', 270: 'غرب'};
    labels.forEach((deg, label) {
      final angle = _rad(deg - heading - 90);
      final pos =
          center + Offset(math.cos(angle), math.sin(angle)) * (radius - 30);
      _drawLabel(canvas, label.tr(language), pos, palette.text, bold: deg == 0);
    });

    // سهم القبلة ومكعب الكعبة عند طرفه (يُخفى إن لا اتجاه ذا معنى).
    if (showBearing) {
      final qiblaAngle = _rad(bearingDegrees - heading - 90);
      final direction = Offset(math.cos(qiblaAngle), math.sin(qiblaAngle));
      final tip = center + direction * (radius - 44);
      canvas.drawLine(
        center,
        tip,
        Paint()
          ..color = palette.primary
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round,
      );
      final perpendicular = Offset(-direction.dy, direction.dx);
      final arrowBase = tip - direction * 16;
      final arrowPath = Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(
          (arrowBase + perpendicular * 8).dx,
          (arrowBase + perpendicular * 8).dy,
        )
        ..lineTo(
          (arrowBase - perpendicular * 8).dx,
          (arrowBase - perpendicular * 8).dy,
        )
        ..close();
      canvas.drawPath(arrowPath, Paint()..color = palette.primary);
      final cubeCenter = center + direction * (radius - 62);
      canvas.drawRect(
        Rect.fromCenter(center: cubeCenter, width: 18, height: 18),
        Paint()..color = palette.text,
      );
      canvas.drawRect(
        Rect.fromCenter(
          center: cubeCenter + const Offset(0, -3),
          width: 18,
          height: 4,
        ),
        Paint()..color = palette.accent,
      );
    }

    // مؤشر أعلى الجهاز (ثابت أعلى الشاشة) ونقطة المركز.
    final markerPath = Path()
      ..moveTo(center.dx, center.dy - radius - 14)
      ..lineTo(center.dx - 8, center.dy - radius - 2)
      ..lineTo(center.dx + 8, center.dy - radius - 2)
      ..close();
    canvas.drawPath(markerPath, Paint()..color = palette.accent);
    canvas.drawCircle(center, 6, Paint()..color = palette.accent);
  }

  void _drawLabel(
    Canvas canvas,
    String text,
    Offset center,
    Color color, {
    bool bold = false,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: 14,
          fontWeight: bold ? FontWeight.bold : FontWeight.normal,
        ),
      ),
      textDirection: language.textDirection,
    )..layout();
    painter.paint(
      canvas,
      center - Offset(painter.width / 2, painter.height / 2),
    );
  }

  @override
  bool shouldRepaint(_CompassPainter oldDelegate) =>
      oldDelegate.bearingDegrees != bearingDegrees ||
      oldDelegate.showBearing != showBearing ||
      oldDelegate.headingDegrees != headingDegrees ||
      oldDelegate.palette != palette ||
      oldDelegate.language != language;
}
