import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import 'package:abu_ride_mobile/core/theme/app_theme.dart';
import 'package:abu_ride_mobile/data/models/active_ride_model.dart';
import 'package:abu_ride_mobile/data/models/driver_profile_model.dart';
import 'package:abu_ride_mobile/data/models/driver_navigation_route_model.dart';
import 'package:abu_ride_mobile/data/models/user_model.dart';
import 'package:abu_ride_mobile/features/auth/session_manager.dart';
import 'package:abu_ride_mobile/features/driver/driver_provider.dart';
import 'package:abu_ride_mobile/features/driver/presentation/driver_home_screen.dart';
import 'package:abu_ride_mobile/features/driver/presentation/driver_navigation_map.dart';
import 'package:abu_ride_mobile/features/driver/presentation/driver_pending_screen.dart';
import 'package:abu_ride_mobile/features/driver/presentation/widgets/driver_active_trip_card.dart';
import 'package:abu_ride_mobile/features/driver/presentation/widgets/driver_shift_card.dart';

import '../unit/driver_provider_test.dart'
    show FakeDriverRepository, FakeLocationService, FakeSessionManager;

void main() {
  group('Driver Experience Screen & Widget Tests', () {
    late FakeDriverRepository fakeDriverRepo;
    late FakeSessionManager sessionManager;
    late DriverProvider driverProvider;

    const testDriverUser = UserModel(
      id: 'driver_user_1',
      email: 'musa.driver@abu.edu.ng',
      fullName: 'Musa Ibrahim',
      role: 'STAFF',
      phone: '+2348011223344',
      isActive: true,
    );

    const testDriverProfile = DriverProfileModel(
      driverId: 'driver_user_1',
      approvalStatus: 'APPROVED',
      isApproved: true,
      isActive: true,
      isSuspended: false,
      isAvailable: true,
      vehicleCategory: 'TRICYCLE',
      authorizedCampuses: ['SAMARU', 'KONGO'],
      vehicleDetails: VehicleDetailsModel(
        plateNumber: 'ABU-KNG-104',
        make: 'Piaggio',
        model: 'Ape City',
        color: 'Green/Yellow',
      ),
    );

    const activeTrip = RideModel(
      id: 'active_ride_99',
      status: 'DRIVER_ASSIGNED',
      driverId: 'driver_user_1',
      passengerId: 'student_42',
      passengerType: 'STUDENT',
      pickup: RideLandmarkPoint(name: 'Senate Building', campus: 'SAMARU'),
      destination:
          RideLandmarkPoint(name: 'Kashim Ibrahim Library', campus: 'SAMARU'),
      fareAmount: 350,
      fareCurrency: 'NGN',
      vehicleCategory: 'TRICYCLE',
      notes: 'Waiting near main steps',
    );

    setUp(() {
      fakeDriverRepo = FakeDriverRepository(mockProfile: testDriverProfile);
      sessionManager = FakeSessionManager();
      sessionManager.setUser(testDriverUser);
      sessionManager.setDriverProfile(testDriverProfile);

      driverProvider = DriverProvider(
        driverRepository: fakeDriverRepo,
        sessionManager: sessionManager,
        locationService: FakeLocationService(),
      );
    });

    tearDown(() {
      driverProvider.dispose();
    });

    Widget createTestApp(Widget child) {
      return MaterialApp(
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: ThemeMode.light,
        home: MultiProvider(
          providers: [
            ChangeNotifierProvider<SessionManager>.value(value: sessionManager),
            ChangeNotifierProvider<DriverProvider>.value(value: driverProvider),
          ],
          child: Scaffold(body: child),
        ),
      );
    }

    testWidgets(
        'DriverHomeScreen renders driver greeting, shift card, vehicle card, and offers queue',
        (tester) async {
      await tester.pumpWidget(createTestApp(const DriverHomeScreen()));
      await tester.pumpAndSettle();

      // Header greeting and mode switcher
      expect(find.text('Driver Console'), findsOneWidget);
      expect(find.text('Musa Ibrahim'), findsWidgets);
      expect(find.text('Switch to Passenger'), findsOneWidget);

      // Shift status card
      expect(find.text('TRICYCLE'), findsWidgets);

      // Vehicle details card
      expect(find.text('Accredited Vehicle'), findsOneWidget);
      expect(find.text('ABU-KNG-104'), findsOneWidget);
      expect(find.text('SAMARU, KONGO'), findsOneWidget);

      // Dispatch queue section
      expect(find.textContaining('Dispatch Queue'), findsOneWidget);
    });

    testWidgets(
        'Map tab with no ride shows driver GPS and no passenger markers',
        (tester) async {
      await tester.pumpWidget(createTestApp(const DriverHomeScreen()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Map'));
      await tester.pumpAndSettle();

      expect(find.byType(DriverNavigationMap), findsOneWidget);
      expect(find.byKey(const ValueKey('driver_location_marker')),
          findsAtLeastNWidgets(1));
      expect(
          find.byKey(const ValueKey('pickup_location_marker')), findsNothing);
      expect(find.byKey(const ValueKey('destination_location_marker')),
          findsNothing);
      expect(find.text('No active trip'), findsOneWidget);
    });

    testWidgets('Assigned ride map shows three markers and pickup road route',
        (tester) async {
      final mappedRide = RideModel(
        id: activeTrip.id,
        status: 'DRIVER_ASSIGNED',
        driverId: testDriverUser.id,
        passengerId: 'student_42',
        pickup: const RideLandmarkPoint(
          name: 'Senate Building',
          campus: 'SAMARU',
          latitude: 11.1523,
          longitude: 7.6534,
        ),
        destination: const RideLandmarkPoint(
          name: 'Kashim Ibrahim Library',
          campus: 'SAMARU',
          latitude: 11.1578,
          longitude: 7.6481,
        ),
        fareAmount: 350,
        fareCurrency: 'NGN',
        vehicleCategory: 'TRICYCLE',
      );
      sessionManager.setActiveRide(mappedRide);
      fakeDriverRepo.navigationRouteLoader =
          (rideId) async => DriverNavigationRoute(
                rideId: rideId,
                target: 'pickup',
                targetName: 'Senate Building',
                distanceMeters: 1500,
                durationSeconds: 390,
                points: const [
                  LatLng(11.1500, 7.6400),
                  LatLng(11.1523, 7.6534),
                ],
              );

      await tester.pumpWidget(createTestApp(const DriverHomeScreen()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Map'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('driver_location_marker')),
          findsAtLeastNWidgets(1));
      expect(find.byKey(const ValueKey('pickup_location_marker')),
          findsAtLeastNWidgets(1));
      expect(find.byKey(const ValueKey('destination_location_marker')),
          findsAtLeastNWidgets(1));
      expect(find.text('Navigate to pickup'), findsOneWidget);
      expect(fakeDriverRepo.requestedNavigationRideIds, [activeTrip.id]);
      expect(find.text('1.5 km • 7 min by road'), findsOneWidget);

      sessionManager.setActiveRide(RideModel(
        id: mappedRide.id,
        status: 'TRIP_IN_PROGRESS',
        driverId: mappedRide.driverId,
        passengerId: mappedRide.passengerId,
        pickup: mappedRide.pickup,
        destination: mappedRide.destination,
        fareAmount: mappedRide.fareAmount,
        fareCurrency: mappedRide.fareCurrency,
        vehicleCategory: mappedRide.vehicleCategory,
      ));
      fakeDriverRepo.navigationRouteLoader =
          (rideId) async => DriverNavigationRoute(
                rideId: rideId,
                target: 'destination',
                targetName: 'Kashim Ibrahim Library',
                distanceMeters: 900,
                durationSeconds: 240,
                points: const [
                  LatLng(11.1523, 7.6534),
                  LatLng(11.1578, 7.6481),
                ],
              );
      await tester.pumpAndSettle();

      expect(find.text('Navigate to destination'), findsOneWidget);
      expect(find.text('900 m • 4 min by road'), findsOneWidget);
      expect(fakeDriverRepo.requestedNavigationRideIds,
          [activeTrip.id, activeTrip.id]);
      driverProvider.stopTelemetry();
    });

    testWidgets('DriverShiftCard renders 48dp switch target and toggles state',
        (tester) async {
      await tester.pumpWidget(createTestApp(
        DriverShiftCard(
          driverProvider: driverProvider,
          sessionManager: sessionManager,
        ),
      ));
      await tester.pumpAndSettle();

      // Find switch
      final switchFinder = find.byType(Switch);
      expect(switchFinder, findsOneWidget);

      // Verify >= 48dp interactive size
      final switchSize = tester.getSize(find
          .ancestor(
            of: switchFinder,
            matching: find.byType(SizedBox),
          )
          .first);
      expect(switchSize.width, greaterThanOrEqualTo(48.0));
      expect(switchSize.height, greaterThanOrEqualTo(48.0));

      // Toggle switch
      await tester.tap(switchFinder);
      await tester.pumpAndSettle();

      expect(driverProvider.isOnline, isFalse);
    });

    testWidgets(
        'DriverActiveTripCard renders 4-stage timeline and Arrive CTA with >= 48dp target',
        (tester) async {
      sessionManager.setActiveRide(activeTrip);

      await tester.pumpWidget(createTestApp(
        DriverActiveTripCard(
          activeRide: activeTrip,
          driverProvider: driverProvider,
        ),
      ));
      await tester.pumpAndSettle();

      // Trip information
      expect(find.textContaining('Assigned Trip ('), findsOneWidget);
      expect(find.textContaining('Senate Building'), findsOneWidget);
      expect(find.textContaining('Kashim Ibrahim Library'), findsOneWidget);
      expect(find.textContaining('₦350'), findsOneWidget);
      expect(find.textContaining('Waiting near main steps'), findsOneWidget);

      // 4-stage lifecycle timeline steps
      expect(find.text('Assigned'), findsOneWidget);
      expect(find.text('Arrived'), findsOneWidget);
      expect(find.text('In Progress'), findsOneWidget);
      expect(find.text('Complete'), findsOneWidget);

      // Primary Action button: "Report Arrival at Pickup"
      final arriveBtnFinder = find.text('Report Arrival at Pickup');
      expect(arriveBtnFinder, findsOneWidget);

      final btnSize = tester.getSize(find.ancestor(
        of: arriveBtnFinder,
        matching: find.byType(ElevatedButton),
      ));
      expect(btnSize.height, greaterThanOrEqualTo(48.0));

      // Stop telemetry timer before test completes
      driverProvider.stopTelemetry();
    });

    testWidgets(
        'DriverPendingScreen renders pending accreditation and 48dp action buttons',
        (tester) async {
      const pendingProfile = DriverProfileModel(
        driverId: 'driver_user_1',
        approvalStatus: 'PENDING',
        isApproved: false,
        isActive: false,
        isSuspended: false,
        isAvailable: false,
        vehicleCategory: 'TRICYCLE',
        authorizedCampuses: ['SAMARU'],
        vehicleDetails: VehicleDetailsModel(
          plateNumber: 'ABU-KNG-104',
          make: 'Piaggio',
          model: 'Ape City',
          color: 'Green/Yellow',
        ),
      );
      sessionManager.setDriverProfile(pendingProfile);

      await tester.pumpWidget(createTestApp(const DriverPendingScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Driver Accreditation Status'), findsOneWidget);
      expect(find.text('Accreditation Pending Review'), findsOneWidget);
      expect(
        find.textContaining('undergoing administrative and vehicle inspection'),
        findsOneWidget,
      );

      // Verify Action buttons have >= 48dp touch targets
      final checkStatusBtn = find.text('Check Accreditation Status');
      expect(checkStatusBtn, findsOneWidget);
      final checkSize = tester.getSize(find.ancestor(
        of: checkStatusBtn,
        matching: find.byType(ElevatedButton),
      ));
      expect(checkSize.height, greaterThanOrEqualTo(48.0));

      final continuePassengerBtn = find.text('Continue as Passenger');
      expect(continuePassengerBtn, findsOneWidget);
      final contSize = tester.getSize(find.ancestor(
        of: continuePassengerBtn,
        matching: find.byType(OutlinedButton),
      ));
      expect(contSize.height, greaterThanOrEqualTo(48.0));
    });
  });
}
