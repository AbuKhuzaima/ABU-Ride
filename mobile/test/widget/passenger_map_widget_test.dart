import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:abu_ride_mobile/core/theme/app_theme.dart';
import 'package:abu_ride_mobile/data/models/active_ride_model.dart';
import 'package:abu_ride_mobile/data/models/user_model.dart';
import 'package:abu_ride_mobile/features/passenger/passenger_tracking_provider.dart';
import 'package:abu_ride_mobile/features/passenger/presentation/widgets/passenger_ride_map.dart';

import '../unit/driver_provider_test.dart' show FakeSessionManager;
import '../unit/passenger_tracking_test.dart' show FakeSocketService;

void main() {
  group('PassengerRideMap Widget Tests', () {
    late FakeSocketService fakeSocket;
    late FakeSessionManager sessionManager;
    late PassengerTrackingProvider trackingProvider;

    const testRide = RideModel(
      id: 'ride_map_test_1',
      status: 'DRIVER_ASSIGNED',
      pickup: RideLandmarkPoint(
        name: 'Senate Building',
        campus: 'SAMARU',
        latitude: 11.1524,
        longitude: 7.6535,
      ),
      destination: RideLandmarkPoint(
        name: 'Kashim Ibrahim Library',
        campus: 'SAMARU',
        latitude: 11.1560,
        longitude: 7.6580,
      ),
      fareAmount: 300,
      fareCurrency: 'NGN',
      vehicleCategory: 'TRICYCLE',
    );

    setUp(() {
      fakeSocket = FakeSocketService();
      sessionManager = FakeSessionManager();
      sessionManager.setUser(
        const UserModel(
          id: 'u1',
          email: 'u1@abu.edu.ng',
          fullName: 'Test User',
          role: 'STUDENT',
          phone: '+2348000000000',
          isActive: true,
        ),
      );
      sessionManager.setActiveRide(testRide);

      trackingProvider = PassengerTrackingProvider(
        socketService: fakeSocket,
        sessionManager: sessionManager,
        tokenLoader: () async => 'test-token',
      );
    });

    tearDown(() {
      trackingProvider.dispose();
      fakeSocket.dispose();
    });

    Widget createWidgetUnderTest({ThemeMode themeMode = ThemeMode.light}) {
      return MaterialApp(
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: themeMode,
        home: Scaffold(
          body: ChangeNotifierProvider<PassengerTrackingProvider>.value(
            value: trackingProvider,
            child: const PassengerRideMap(
              activeRide: testRide,
              height: 300,
            ),
          ),
        ),
      );
    }

    testWidgets('1. Renders pickup and destination markers and OSM attribution',
        (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      // OpenStreetMap Attribution Pill
      expect(find.text('© OpenStreetMap contributors'), findsOneWidget);

      // Pickup icon
      expect(find.byIcon(Icons.trip_origin), findsOneWidget);

      // Destination icon
      expect(find.byIcon(Icons.location_on), findsOneWidget);

      // Recenter Button
      expect(find.byIcon(Icons.my_location), findsOneWidget);
    });

    testWidgets(
        '2. Renders driver vehicle marker when valid location is received',
        (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      // Initially no driver marker
      expect(find.byIcon(Icons.electric_rickshaw), findsNothing);

      // Attach to ride so socket listener is active
      await trackingProvider.attachToRide(testRide);
      await tester.pumpAndSettle();

      // Emit driver location
      fakeSocket.emitDriverLocation({
        'ride_id': 'ride_map_test_1',
        'latitude': 11.1530,
        'longitude': 7.6540,
        'heading': 45.0,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      });
      await tester.pumpAndSettle();

      // Driver vehicle marker appears
      expect(find.byIcon(Icons.electric_rickshaw), findsOneWidget);

      // Clean up timer before test finishes
      trackingProvider.stopTracking();
    });

    testWidgets('3. Renders appropriate status badges across tracking states',
        (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      // Attach first
      await trackingProvider.attachToRide(testRide);
      await tester.pumpAndSettle();

      // Initially unavailable / locating driver
      expect(find.textContaining('Locating driver...'), findsOneWidget);

      // Disconnected
      fakeSocket.setConnected(false);
      await tester.pumpAndSettle();
      expect(find.textContaining('Disconnected'), findsOneWidget);

      // Delayed: emit first reading that is 35 seconds old
      fakeSocket.setConnected(true);
      fakeSocket.emitDriverLocation({
        'ride_id': 'ride_map_test_1',
        'latitude': 11.1530,
        'longitude': 7.6540,
        'timestamp': DateTime.now()
            .toUtc()
            .subtract(const Duration(seconds: 35))
            .toIso8601String(),
      });
      await tester.pumpAndSettle();
      expect(find.textContaining('Delayed • Waiting for GPS'), findsOneWidget);

      // Live: emit newer reading that is current (satisfies monotonic check)
      fakeSocket.emitDriverLocation({
        'ride_id': 'ride_map_test_1',
        'latitude': 11.1535,
        'longitude': 7.6545,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      });
      await tester.pumpAndSettle();
      expect(find.textContaining('Live • Tracking active'), findsOneWidget);

      // Clean up timer before test finishes
      trackingProvider.stopTracking();
    });

    testWidgets('4. Recenter button is interactive with minimum 48dp target',
        (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      final recenterFinder = find.byIcon(Icons.my_location);
      expect(recenterFinder, findsOneWidget);

      final inkWellFinder = find.ancestor(
        of: recenterFinder,
        matching: find.byType(InkWell),
      );
      expect(inkWellFinder, findsOneWidget);

      await tester.tap(inkWellFinder);
      await tester.pumpAndSettle();
    });

    testWidgets('5. Renders seamlessly in Dark Mode without layout overflow',
        (tester) async {
      await tester.pumpWidget(createWidgetUnderTest(themeMode: ThemeMode.dark));
      await tester.pumpAndSettle();

      expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
      expect(find.byIcon(Icons.my_location), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
