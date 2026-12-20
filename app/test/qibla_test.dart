import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/qibla.dart';

// القيم المرجعية محسوبة بصيغة الدائرة العظمى إلى الكعبة
// (21.4225, 39.8262) ومتحقق منها خارجيًا قبل كتابة الاختبار:
// القاهرة 136.14°، لندن 118.99°، نيويورك 58.48°، جاكرتا 295.15°.
void main() {
  group('حساب اتجاه القبلة', () {
    test('القاهرة نحو 136 درجة جنوب شرق', () {
      final bearing = qiblaBearingDegrees(
        latitude: 30.0444,
        longitude: 31.2357,
      );
      expect(bearing, closeTo(136.14, 0.5));
      expect(cardinalDirectionArabic(bearing), 'جنوب شرق');
    });

    test('لندن نحو 119 درجة', () {
      expect(
        qiblaBearingDegrees(latitude: 51.5074, longitude: -0.1278),
        closeTo(118.99, 0.5),
      );
    });

    test('نيويورك نحو 58 درجة شمال شرق', () {
      final bearing = qiblaBearingDegrees(
        latitude: 40.7128,
        longitude: -74.0060,
      );
      expect(bearing, closeTo(58.48, 0.5));
      expect(cardinalDirectionArabic(bearing), 'شمال شرق');
    });

    test('جاكرتا نحو 295 درجة شمال غرب', () {
      final bearing = qiblaBearingDegrees(
        latitude: -6.2088,
        longitude: 106.8456,
      );
      expect(bearing, closeTo(295.15, 0.5));
      expect(cardinalDirectionArabic(bearing), 'شمال غرب');
    });

    test('المسافة من القاهرة نحو 1287 كم، ومن الكعبة صفر', () {
      expect(
        qiblaDistanceKm(latitude: 30.0444, longitude: 31.2357),
        closeTo(1287, 15),
      );
      expect(
        qiblaDistanceKm(latitude: kaabaLatitude, longitude: kaabaLongitude),
        closeTo(0, 0.001),
      );
      expect(
        qiblaBearingDegrees(latitude: kaabaLatitude, longitude: kaabaLongitude),
        0,
      );
    });

    test('calculateQibla يجمع الاتجاه والمسافة والجهة', () {
      final result = calculateQibla(latitude: 30.0444, longitude: 31.2357);
      expect(result.bearingDegrees, closeTo(136.14, 0.5));
      expect(result.distanceKm, closeTo(1287, 15));
      expect(result.cardinalArabic, 'جنوب شرق');
    });

    test('إحداثيات خارج المجال ترمي ArgumentError', () {
      expect(
        () => qiblaBearingDegrees(latitude: 91, longitude: 0),
        throwsArgumentError,
      );
      expect(
        () => qiblaDistanceKm(latitude: 0, longitude: 181),
        throwsArgumentError,
      );
    });

    test('الفرق الموقّع للاستدارة يمينًا ويسارًا', () {
      expect(
        signedTurnToQibla(headingDegrees: 0, bearingDegrees: 136),
        closeTo(136, 0.001),
      );
      expect(
        signedTurnToQibla(headingDegrees: 180, bearingDegrees: 136),
        closeTo(-44, 0.001),
      );
      expect(
        signedTurnToQibla(headingDegrees: 350, bearingDegrees: 10),
        closeTo(20, 0.001),
      );
    });
  });

  group('منفذ البوصلة', () {
    test('FixedCompassPort بلا قيمة يعني لا حساس', () async {
      expect(await const FixedCompassPort().headingStream.first, isNull);
    });

    test('FixedCompassPort يطبّع القيمة إلى [0, 360)', () async {
      expect(await const FixedCompassPort(370).headingStream.first, 10);
    });

    test('ManualCompassPort يبث القيمة الحالية ثم التحديثات', () async {
      final port = ManualCompassPort(90);
      final seen = <double?>[];
      final sub = port.headingStream.listen(seen.add);
      await Future<void>.delayed(Duration.zero);
      port.setHeading(136);
      port.setHeading(null);
      await Future<void>.delayed(Duration.zero);
      expect(seen, [90, 136, null]);
      await sub.cancel();
      await port.dispose();
    });

    test('ManualCompassPort: ضبط الاتجاه بعد dispose لا يرمي', () async {
      final port = ManualCompassPort(90);
      await port.dispose();
      // add على controller مغلق كان يرمي StateError.
      port.setHeading(180);
      expect(port.headingDegrees, 180);
    });
  });

  group('ويدجت QiblaPage', () {
    testWidgets('بلا حساس: درجة القاهرة وتنبيه غياب الحساس', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: QiblaPage()));
      expect(find.text('القبلة'), findsOneWidget);
      expect(find.textContaining('١٣٦°'), findsWidgets);
      expect(find.textContaining('جنوب شرق'), findsWidgets);
      expect(find.textContaining('١٢٨٧ كم'), findsOneWidget);
      expect(find.textContaining('لا يتوفر حساس بوصلة'), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
      expect(find.byType(Slider), findsOneWidget);
    });

    testWidgets('بحساس ثابت على اتجاه القبلة: متجه نحوها', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: QiblaPage(compassPort: FixedCompassPort(136))),
      );
      await tester.pump();
      expect(find.textContaining('متجه نحو القبلة'), findsOneWidget);
      expect(find.textContaining('لا يتوفر حساس بوصلة'), findsNothing);
      expect(find.byType(Slider), findsNothing);
    });

    testWidgets('بحساس شمالًا: يطلب الاستدارة يمينًا', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: QiblaPage(compassPort: FixedCompassPort(0))),
      );
      await tester.pump();
      expect(find.textContaining('أدر الهاتف يمينًا'), findsOneWidget);
    });

    // منفذ يعيد stream جديدًا عند كل قراءة (Fixed/Manual): لو أخذ
    // الويدجت stream جديدًا في كل build لأعاد StreamBuilder الاشتراك
    // فبثّ القيمة فأعاد البناء بلا نهاية ولم يستقر الإطار أبدًا.
    testWidgets('بحساس ثابت: يستقر الإطار ولا حلقة إعادة بناء', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: QiblaPage(compassPort: FixedCompassPort(136))),
      );
      await tester.pumpAndSettle(
        const Duration(milliseconds: 50),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 5),
      );
      expect(find.textContaining('متجه نحو القبلة'), findsOneWidget);
    });

    testWidgets('تبديل منفذ البوصلة يحدّث الاتجاه المعروض', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: QiblaPage(compassPort: FixedCompassPort(0))),
      );
      await tester.pump();
      expect(find.textContaining('أدر الهاتف يمينًا'), findsOneWidget);
      await tester.pumpWidget(
        const MaterialApp(home: QiblaPage(compassPort: FixedCompassPort(136))),
      );
      await tester.pump();
      expect(find.textContaining('متجه نحو القبلة'), findsOneWidget);
    });
  });
}
