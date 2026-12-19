import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:muaalem_app/i18n.dart';
import 'package:muaalem_app/location.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('تحقق الإحداثيات', () {
    test('يقبل الحدود القصوى ويرفض ما بعدها وNaN واللانهاية', () {
      expect(GeoCoordinates.tryCreate(90, 180), isNotNull);
      expect(GeoCoordinates.tryCreate(-90, -180), isNotNull);
      expect(GeoCoordinates.tryCreate(90.0001, 0), isNull);
      expect(GeoCoordinates.tryCreate(0, -180.0001), isNull);
      expect(GeoCoordinates.tryCreate(double.nan, 0), isNull);
      expect(GeoCoordinates.tryCreate(0, double.infinity), isNull);
      expect(() => GeoCoordinates(91, 0), throwsArgumentError);
      expect(coordinateErrorArabic(30, 31), isNull);
      expect(coordinateErrorArabic(91, 31), contains('خط العرض'));
      expect(coordinateErrorArabic(30, 181), contains('خط الطول'));
    });

    test('الإدخال اليدوي: أرقام عربية وفاصلة واتجاهات', () {
      final arabic = parseManualCoordinates('٣٠٫٠٤٤٤', '٣١,٢٣٥٧');
      expect(arabic.isValid, isTrue);
      expect(arabic.coordinates!.latitude, closeTo(30.0444, 1e-9));
      expect(arabic.coordinates!.longitude, closeTo(31.2357, 1e-9));

      final hemispheres = parseManualCoordinates('33.86 S', '151.21E');
      expect(hemispheres.coordinates!.latitude, closeTo(-33.86, 1e-9));
      expect(hemispheres.coordinates!.longitude, closeTo(151.21, 1e-9));
    });

    test('الإدخال اليدوي الخاطئ يرجع برسالة عربية لا استثناء', () {
      expect(parseManualCoordinates('', '31').errorArabic, contains('العرض'));
      expect(
        parseManualCoordinates('30', 'abc').errorArabic,
        contains('الطول'),
      );
      expect(parseManualCoordinates('95', '31').errorArabic, contains('-90'));
      expect(parseManualCoordinates('30', '200').errorArabic, contains('-180'));
      expect(parseManualCoordinates('NaN', '31').isValid, isFalse);
    });
  });

  group('المدن المعروفة', () {
    test('القاهرة بنفس إحداثيات التطبيق الافتراضية، والبحث يعمل', () {
      final cairo = knownCityById('cairo');
      expect(cairo, isNotNull);
      expect(cairo!.coordinates.latitude, 30.0444);
      expect(cairo.coordinates.longitude, 31.2357);
      expect(LocationChoice.defaultCairo.latitude, cairo.coordinates.latitude);
      expect(searchKnownCities('الإسكندرية').single.id, 'alexandria');
      expect(searchKnownCities('مصر').length, greaterThan(10));
      expect(searchKnownCities('').length, knownCities.length);
      expect(knownCityById('غير-موجودة'), isNull);
      // كل المدن داخل الحدود وبمعرّفات فريدة.
      expect(knownCities.map((c) => c.id).toSet().length, knownCities.length);
    });

    test('اختيار مدينة يتحول لمواقيت وقبلة صالحة', () {
      final choice = LocationChoice.fromCity(knownCityById('alexandria')!);
      expect(choice.source, LocationSource.city);
      expect(choice.displayLabel, 'الإسكندرية');
      final times = choice
          .prayerCalculator(timezoneOffsetHours: 2)
          .calculate(DateTime(2026, 12, 18));
      expect(times.fajr.isBefore(times.sunrise), isTrue);
      expect(times.maghrib.isBefore(times.isha), isTrue);
      final qibla = choice.qibla();
      expect(qibla.bearingDegrees, inInclusiveRange(0, 360));
      expect(qibla.distanceKm, greaterThan(1000));
    });
  });

  group('الحفظ والاستعادة', () {
    test('JSON round-trip لكل المصادر، والتالف يرجع null', () {
      for (final choice in [
        LocationChoice.defaultCairo,
        LocationChoice.fromCity(knownCityById('makkah')!),
        LocationChoice.manual(GeoCoordinates(24.0889, 32.8998)),
        LocationChoice.device(
          GeoCoordinates(30.1, 31.2),
          now: DateTime(2026, 12, 18, 21),
        ),
      ]) {
        final restored = LocationChoice.decode(choice.encode());
        expect(restored, choice);
        expect(restored!.latitude, choice.latitude);
        expect(restored.source, choice.source);
      }
      expect(LocationChoice.decode(null), isNull);
      expect(LocationChoice.decode(''), isNull);
      expect(LocationChoice.decode('ليس JSON'), isNull);
      expect(
        LocationChoice.decode('{"latitude": 999, "longitude": 0}'),
        isNull,
      );
    });

    test('MemoryLocationChoiceStore يحفظ ويستعيد ويمسح', () async {
      final store = MemoryLocationChoiceStore();
      expect(await store.load(), isNull);
      final choice = LocationChoice.fromCity(knownCityById('luxor')!);
      await store.save(choice);
      expect(store.saveCount, 1);
      expect(await store.load(), choice);
      await store.clear();
      expect(await store.load(), isNull);
    });

    test('SharedPrefsLocationChoiceStore يحفظ فعليًا محليًا', () async {
      SharedPreferences.setMockInitialValues({});
      const store = SharedPrefsLocationChoiceStore();
      expect(await store.load(), isNull);
      final choice = LocationChoice.manual(GeoCoordinates(31.2001, 29.9187));
      await store.save(choice);
      expect(await store.load(), choice);
      await store.clear();
      expect(await store.load(), isNull);
    });
  });

  group('إذن الموقع والبديل اليدوي', () {
    test('بدون فعل المستخدم لا يُلمس المنفذ أصلًا', () async {
      final port = FixedLocationPort.failure(
        LocationFailureReason.permissionDenied,
      );
      final manual = LocationChoice.manual(GeoCoordinates(25.6872, 32.6396));
      final resolution = await resolveLocation(
        port: port,
        useDeviceLocation: false,
        fallback: manual,
      );
      expect(port.requestCount, 0);
      expect(resolution.choice, manual);
      expect(resolution.requestedDevice, isFalse);
    });

    test('رفض الإذن يرجع للاختيار اليدوي السابق مع السبب', () async {
      final port = FixedLocationPort.failure(
        LocationFailureReason.permissionDenied,
      );
      final manual = LocationChoice.manual(GeoCoordinates(25.6872, 32.6396));
      final resolution = await resolveLocation(
        port: port,
        useDeviceLocation: true,
        fallback: manual,
      );
      expect(port.requestCount, 1);
      expect(resolution.choice, manual);
      expect(resolution.usedFallback, isTrue);
      expect(resolution.failureReason, LocationFailureReason.permissionDenied);
    });

    test('رفض نهائي/خدمة مغلقة بلا بديل يرجع للافتراضي', () async {
      for (final reason in [
        LocationFailureReason.permissionDeniedForever,
        LocationFailureReason.serviceDisabled,
        LocationFailureReason.timeout,
      ]) {
        final resolution = await resolveLocation(
          port: FixedLocationPort.failure(reason),
          useDeviceLocation: true,
        );
        expect(resolution.choice, LocationChoice.defaultCairo);
        expect(resolution.failureReason, reason);
        expect(reason.arabicGuidance, isNotEmpty);
      }
    });

    test('نجاح الجهاز يعطي اختيار جهاز بإحداثياته', () async {
      final resolution = await resolveLocation(
        port: FixedLocationPort.success(GeoCoordinates(31.0409, 31.3785)),
        useDeviceLocation: true,
        fallback: LocationChoice.defaultCairo,
      );
      expect(resolution.usedFallback, isFalse);
      expect(resolution.choice.source, LocationSource.device);
      // تُقرَّب إحداثيات الجهاز لثلاث خانات (~100م) قبل الحفظ خصوصيةً.
      expect(resolution.choice.latitude, closeTo(31.0409, 0.001));
      expect(resolution.choice.longitude, closeTo(31.3785, 0.001));
    });
  });

  group('LocationPickerCard', () {
    Widget wrap(Widget child) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

    testWidgets('لا يطلب الإذن عند الفتح، والرفض يعرض البديل اليدوي', (
      tester,
    ) async {
      final port = FixedLocationPort.failure(
        LocationFailureReason.permissionDenied,
      );
      final store = MemoryLocationChoiceStore();
      LocationChoice? changed;
      await tester.pumpWidget(
        wrap(
          LocationPickerCard(
            port: port,
            store: store,
            onChanged: (choice) => changed = choice,
          ),
        ),
      );
      await tester.pump();
      expect(port.requestCount, 0);
      expect(find.textContaining('الموقع اختياري'), findsOneWidget);
      expect(find.textContaining('القاهرة'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('useDeviceLocationButton')));
      await tester.pumpAndSettle();
      expect(port.requestCount, 1);
      expect(find.textContaining('لم يُمنح إذن الموقع'), findsOneWidget);
      expect(find.textContaining('اختر مدينتك'), findsOneWidget);
      // الرفض لا يغيّر الاختيار ولا يحفظ شيئًا.
      expect(changed, isNull);
      expect(store.saveCount, 0);
      expect(find.byKey(const ValueKey('knownCityDropdown')), findsOneWidget);
      expect(find.byKey(const ValueKey('manualLatitudeField')), findsOneWidget);
    });

    testWidgets('إدخال يدوي صالح يُحفظ ويُبلَّغ، والخاطئ يُرفض برسالة', (
      tester,
    ) async {
      final store = MemoryLocationChoiceStore();
      LocationChoice? changed;
      await tester.pumpWidget(
        wrap(
          LocationPickerCard(
            port: FixedLocationPort.failure(LocationFailureReason.unavailable),
            store: store,
            onChanged: (choice) => changed = choice,
          ),
        ),
      );
      await tester.enterText(
        find.byKey(const ValueKey('manualLatitudeField')),
        '95',
      );
      await tester.enterText(
        find.byKey(const ValueKey('manualLongitudeField')),
        '31.2',
      );
      await tester.tap(find.byKey(const ValueKey('saveManualLocationButton')));
      await tester.pumpAndSettle();
      expect(find.textContaining('خط العرض يجب'), findsOneWidget);
      expect(changed, isNull);
      expect(store.saveCount, 0);

      await tester.enterText(
        find.byKey(const ValueKey('manualLatitudeField')),
        '24.0889',
      );
      await tester.enterText(
        find.byKey(const ValueKey('manualLongitudeField')),
        '32.8998',
      );
      await tester.tap(find.byKey(const ValueKey('saveManualLocationButton')));
      await tester.pumpAndSettle();
      expect(changed, isNotNull);
      expect(changed!.source, LocationSource.manual);
      expect(changed!.latitude, 24.0889);
      expect(await store.load(), changed);
    });

    testWidgets('بحث المدينة واختيارها من القائمة يُحفظ ويُبلَّغ', (
      tester,
    ) async {
      final store = MemoryLocationChoiceStore();
      LocationChoice? changed;
      await tester.pumpWidget(
        wrap(
          LocationPickerCard(
            port: FixedLocationPort.failure(LocationFailureReason.unavailable),
            store: store,
            onChanged: (choice) => changed = choice,
          ),
        ),
      );
      await tester.enterText(
        find.byKey(const ValueKey('knownCitySearchField')),
        'أسوان',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('knownCityDropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('أسوان — مصر').last);
      await tester.pumpAndSettle();
      expect(changed, isNotNull);
      expect(changed!.cityId, 'aswan');
      expect(changed!.source, LocationSource.city);
      expect(await store.load(), changed);
    });

    testWidgets('لا فيض على عرض ضيق (320) مع خط كبير 200% عربيًا وإنجليزيًا', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final language in AppLanguage.values) {
        await tester.pumpWidget(
          MaterialApp(
            home: AppLanguageScope(
              language: language,
              child: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(2)),
                child: Scaffold(
                  body: SingleChildScrollView(
                    child: LocationPickerCard(
                      port: FixedLocationPort.failure(
                        LocationFailureReason.permissionDeniedForever,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(
          tester.takeException(),
          isNull,
          reason: 'overflow at rest, $language',
        );

        // حالة الفشل (رسالة + زر الإعدادات) جزء من البطاقة أيضًا.
        await tester.ensureVisible(
          find.byKey(const ValueKey('useDeviceLocationButton')),
        );
        await tester.tap(find.byKey(const ValueKey('useDeviceLocationButton')));
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'overflow in failure state, $language',
        );

        // ورسالة خطأ الإدخال اليدوي.
        await tester.ensureVisible(
          find.byKey(const ValueKey('manualLatitudeField')),
        );
        await tester.enterText(
          find.byKey(const ValueKey('manualLatitudeField')),
          '95',
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('saveManualLocationButton')),
        );
        await tester.tap(
          find.byKey(const ValueKey('saveManualLocationButton')),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'overflow in manual-error state, $language',
        );
      }
    });

    testWidgets('حقول الإحداثيات تتكدس عند الضيق وتتجاور عند العريض', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      Widget card() => wrap(
        LocationPickerCard(
          port: FixedLocationPort.failure(LocationFailureReason.unavailable),
        ),
      );
      // 320dp: الحقلان عموديان بعرض البطاقة الكامل حتى لا
      // يُقتطع عنوانا «خط العرض/الطول» مع خط كبير.
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(card());
      await tester.pump();
      final latNarrow = tester.getRect(
        find.byKey(const ValueKey('manualLatitudeField')),
      );
      final lngNarrow = tester.getRect(
        find.byKey(const ValueKey('manualLongitudeField')),
      );
      expect(lngNarrow.top, greaterThan(latNarrow.bottom));
      expect(latNarrow.width, greaterThan(250));
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(800, 900);
      await tester.pumpWidget(card());
      await tester.pump();
      final latWide = tester.getRect(
        find.byKey(const ValueKey('manualLatitudeField')),
      );
      final lngWide = tester.getRect(
        find.byKey(const ValueKey('manualLongitudeField')),
      );
      expect(latWide.top, lngWide.top);
      // RTL: خط الطول يسار خط العرض؛ المهم التجاور بلا تراكب.
      expect(lngWide.right, lessThan(latWide.left));
      expect(tester.takeException(), isNull);
    });

    testWidgets('رسالتا الرفض والخطأ اليدوي منطقتان حيتان لقارئ الشاشة', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        wrap(
          LocationPickerCard(
            port: FixedLocationPort.failure(
              LocationFailureReason.permissionDenied,
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('useDeviceLocationButton')));
      await tester.pumpAndSettle();
      final failureData = tester
          .getSemantics(find.textContaining('لم يُمنح إذن الموقع'))
          .getSemanticsData();
      expect(failureData.label, contains('لم يُمنح إذن الموقع'));
      expect(failureData.flagsCollection.isLiveRegion, isTrue);

      await tester.enterText(
        find.byKey(const ValueKey('manualLatitudeField')),
        '95',
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('saveManualLocationButton')),
      );
      await tester.tap(find.byKey(const ValueKey('saveManualLocationButton')));
      await tester.pumpAndSettle();
      final errorData = tester
          .getSemantics(find.textContaining('خط العرض يجب'))
          .getSemanticsData();
      expect(errorData.label, contains('خط العرض يجب'));
      expect(errorData.flagsCollection.isLiveRegion, isTrue);
      handle.dispose();
    });

    testWidgets('يستعيد المحفوظ عند الفتح بلا طلب إذن ويُبلّغ الوالد', (
      tester,
    ) async {
      final saved = LocationChoice.fromCity(knownCityById('aswan')!);
      final port = FixedLocationPort.failure(
        LocationFailureReason.permissionDenied,
      );
      LocationChoice? changed;
      await tester.pumpWidget(
        wrap(
          LocationPickerCard(
            port: port,
            store: MemoryLocationChoiceStore(saved),
            onChanged: (choice) => changed = choice,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(port.requestCount, 0);
      expect(changed, saved);
      expect(find.textContaining('الحالي: أسوان'), findsOneWidget);
    });

    testWidgets('تحديث خارجي أحدث لا تطغى عليه نتيجة جهاز متأخرة', (
      tester,
    ) async {
      final port = _DelayedLocationPort();
      final aswan = LocationChoice.fromCity(knownCityById('aswan')!);
      LocationChoice? changed;
      Widget card(LocationChoice? initial) => wrap(
        LocationPickerCard(
          initialChoice: initial,
          port: port,
          onChanged: (choice) => changed = choice,
        ),
      );
      await tester.pumpWidget(card(null));
      await tester.tap(find.byKey(const ValueKey('useDeviceLocationButton')));
      await tester.pump();
      expect(port.requestCount, 1);
      // الوالد يغيّر الاختيار أثناء انتظار الجهاز.
      await tester.pumpWidget(card(aswan));
      expect(find.textContaining('الحالي: أسوان'), findsOneWidget);
      // نتيجة الجهاز المتأخرة تصل بعدها: تُهمل ولا تُبلَّغ.
      port.complete(
        LocationSuccess(
          LocationChoice.device(GeoCoordinates(31.2001, 29.9187)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('الحالي: أسوان'), findsOneWidget);
      expect(changed, isNull);
    });
  });
}

/// منفذ جهاز يعلّق النتيجة حتى يكملها الاختبار (سباق التحديثات).
class _DelayedLocationPort extends LocationPort {
  final _completer = Completer<LocationAttempt>();
  int requestCount = 0;

  void complete(LocationAttempt attempt) => _completer.complete(attempt);

  @override
  Future<LocationAttempt> requestCurrentLocation() {
    requestCount++;
    return _completer.future;
  }
}
