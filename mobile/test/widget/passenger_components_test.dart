import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:abu_ride_mobile/core/storage/secure_storage_service.dart';
import 'package:abu_ride_mobile/core/theme/app_theme.dart';
import 'package:abu_ride_mobile/core/theme/theme_provider.dart';
import 'package:abu_ride_mobile/data/models/active_ride_model.dart';
import 'package:abu_ride_mobile/data/models/landmark_model.dart';
import 'package:abu_ride_mobile/data/models/quote_model.dart';
import 'package:abu_ride_mobile/data/models/user_model.dart';
import 'package:abu_ride_mobile/features/auth/session_manager.dart';
import 'package:abu_ride_mobile/features/passenger/presentation/widgets/active_ride_card.dart';
import 'package:abu_ride_mobile/features/passenger/presentation/widgets/fare_estimate_card.dart';
import 'package:abu_ride_mobile/features/passenger/presentation/widgets/landmark_route_card.dart';
import 'package:abu_ride_mobile/features/passenger/presentation/widgets/vehicle_selector.dart';
import 'package:abu_ride_mobile/features/profile/presentation/profile_screen.dart';

import 'passenger_home_screen_test.dart' show FakeSessionManager;

void main() {
  group('Milestone 4.3 Passenger Component Widget Tests', () {
    const samaruOrigin = LandmarkModel(
      id: 'lm_senate',
      code: 'SENATE',
      name: 'Senate Building',
      campus: 'SAMARU',
      longitude: 7.6534,
      latitude: 11.1523,
    );

    const samaruDestination = LandmarkModel(
      id: 'lm_north_gate',
      code: 'NORTH_GATE',
      name: 'North Gate',
      campus: 'SAMARU',
      longitude: 7.6512,
      latitude: 11.1610,
    );

    testWidgets(
        'LandmarkRouteCard renders timeline indicators and landmark names',
        (WidgetTester tester) async {
      LandmarkModel? selectedPickup = samaruOrigin;
      LandmarkModel? selectedDestination;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return LandmarkRouteCard(
                  campus: 'SAMARU',
                  availableLandmarks: const [samaruOrigin, samaruDestination],
                  pickupLandmark: selectedPickup,
                  destinationLandmark: selectedDestination,
                  onPickupSelected: (lm) => setState(() => selectedPickup = lm),
                  onDestinationSelected: (lm) =>
                      setState(() => selectedDestination = lm),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('PICKUP LOCATION'), findsOneWidget);
      expect(find.text('Senate Building'), findsOneWidget);
      expect(find.text('DESTINATION LOCATION'), findsOneWidget);
      expect(find.text('Tap to choose destination landmark'), findsOneWidget);
      expect(find.byIcon(Icons.location_on), findsOneWidget);
    });

    testWidgets(
        'VehicleSelector renders options with dynamic fares and neutral unavailable state',
        (WidgetTester tester) async {
      String selected = 'TRICYCLE';

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return VehicleSelector(
                  selectedCategory: selected,
                  tricycleFare: 250.0,
                  carFare: 500.0,
                  onCategorySelected: (cat) => setState(() => selected = cat),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Vehicle Type'), findsOneWidget);
      expect(find.text('Tricycle'), findsOneWidget);
      expect(find.text('₦250'), findsOneWidget);
      expect(find.text('Car'), findsOneWidget);
      expect(find.text('₦500'), findsOneWidget);
      expect(find.text('Motorcycle'), findsOneWidget);
      expect(find.text('Currently unavailable'), findsOneWidget);

      // Select Car
      await tester.tap(find.text('Car'));
      await tester.pumpAndSettle();
      expect(selected, 'CAR');

      // Tap Motorcycle -> neutral snackbar
      await tester.tap(find.text('Motorcycle'));
      await tester.pump();
      expect(
        find.text('Motorcycle service is currently unavailable.'),
        findsOneWidget,
      );
    });

    testWidgets(
        'FareEstimateCard displays fare, breakdown, and reactive countdown',
        (WidgetTester tester) async {
      final quote = QuoteModel(
        id: 'q_preview_1',
        pickup: const RideLandmarkPoint(name: 'Senate', campus: 'SAMARU'),
        destination:
            const RideLandmarkPoint(name: 'North Gate', campus: 'SAMARU'),
        vehicleCategory: 'CAR',
        distanceMeters: 1500,
        durationSeconds: 360,
        fareBreakdown: const FareBreakdownModel(
          baseFare: 250,
          distanceFare: 150,
          durationFare: 70,
          minimumFare: 300,
          rawTotal: 470,
          totalFare: 470,
        ),
        priceLockHash: 'lock_hash_123',
        isExpired: false,
        expiresAt: DateTime.now().add(const Duration(seconds: 45)),
        createdAt: DateTime.now(),
      );

      bool refreshed = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: FareEstimateCard(
              quote: quote,
              countdownSeconds: 45, // Urgency state <= 60s
              onRefreshQuote: () => refreshed = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('CAR Quote'), findsOneWidget);
      expect(find.text('₦470'), findsOneWidget);
      expect(find.text('1.5 km'), findsOneWidget);
      expect(find.text('6 mins'), findsOneWidget);
      expect(find.text('Base Fare'), findsOneWidget);
      expect(find.text('Price lock expiring: 00:45'), findsOneWidget);

      // Pump with expired state
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: FareEstimateCard(
              quote: quote,
              countdownSeconds: 0,
              onRefreshQuote: () => refreshed = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
          find.text('Quote expired. Refresh to update fare.'), findsOneWidget);
      expect(find.text('Refresh'), findsOneWidget);

      await tester.tap(find.text('Refresh'));
      expect(refreshed, isTrue);
    });

    testWidgets('ActiveRideCard renders ride code, route, and cancellation',
        (WidgetTester tester) async {
      const activeRide = RideModel(
        id: 'ride_active_abc',
        rideCode: 'ABU-RIDE-001',
        status: 'DRIVER_ASSIGNED',
        driverId: 'drv_1',
        pickup: RideLandmarkPoint(name: 'Senate Building', campus: 'SAMARU'),
        destination: RideLandmarkPoint(name: 'North Gate', campus: 'SAMARU'),
        fareAmount: 300.0,
        fareCurrency: 'NGN',
        vehicleCategory: 'TRICYCLE',
        driverInfo: {'name': 'Umar Driver'},
      );

      bool cancelRequested = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: ActiveRideCard(
              activeRide: activeRide,
              isCancelling: false,
              onCancelRequested: () => cancelRequested = true,
              showMap: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Active Ride (ABU-RIDE-001)'), findsOneWidget);
      expect(find.text('Pickup: Senate Building'), findsOneWidget);
      expect(find.text('Destination: North Gate'), findsOneWidget);
      expect(find.text('Fare: ₦300 (TRICYCLE)'), findsOneWidget);
      expect(find.text('Driver: Umar Driver'), findsOneWidget);
      expect(find.text('Cancel Ride'), findsOneWidget);

      // Tap Cancel Ride -> shows confirm dialog
      await tester.tap(find.text('Cancel Ride'));
      await tester.pumpAndSettle();

      expect(find.text('Cancel Ride Request'), findsOneWidget);
      expect(find.text('Keep Ride'), findsOneWidget);

      // Confirm in dialog
      await tester.tap(find.text('Confirm Cancel'));
      await tester.pumpAndSettle();

      expect(cancelRequested, isTrue);
    });

    testWidgets(
        'ProfileScreen renders user details, security badge, and sign out',
        (WidgetTester tester) async {
      final session = FakeSessionManager();
      session.setUser(
        const UserModel(
          id: 'usr_amina',
          fullName: 'Amina Bello',
          email: 'amina@abu.edu.ng',
          phone: '+2348011223344',
          role: 'STUDENT',
          matricNumber: 'U22CS1020',
          campusResidence: 'Alexander Hall / Computer Science',
          isActive: true,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: ChangeNotifierProvider<SessionManager>.value(
            value: session,
            child: const ProfileScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Account Profile'), findsOneWidget);
      expect(find.text('Amina Bello'), findsOneWidget);
      expect(find.text('STUDENT'), findsOneWidget);
      expect(find.text('amina@abu.edu.ng'), findsOneWidget);
      expect(find.text('+2348011223344'), findsOneWidget);
      expect(find.text('U22CS1020'), findsOneWidget);
      expect(find.text('Alexander Hall / Computer Science'), findsOneWidget);
      expect(find.text('View Ride History'), findsOneWidget);
      expect(find.text('Encrypted Session Active'), findsOneWidget);
      expect(find.text('Sign Out'), findsOneWidget);
    });

    testWidgets(
        'ProfileScreen renders appearance selector and switches theme mode dynamically',
        (WidgetTester tester) async {
      final session = FakeSessionManager();
      session.setUser(
        const UserModel(
          id: 'usr_amina',
          fullName: 'Amina Bello',
          email: 'amina@abu.edu.ng',
          phone: '+2348011223344',
          role: 'STUDENT',
          matricNumber: 'U22CS1020',
          isActive: true,
        ),
      );

      final storage = _TestSecureStorage();
      final themeProvider = ThemeProvider(storageService: storage);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<SessionManager>.value(value: session),
            ChangeNotifierProvider<ThemeProvider>.value(value: themeProvider),
          ],
          child: const MaterialApp(
            home: ProfileScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Appearance'), findsOneWidget);
      expect(find.text('System'), findsOneWidget);
      expect(find.text('Light'), findsOneWidget);
      expect(find.text('Dark'), findsOneWidget);

      expect(themeProvider.themeMode, ThemeMode.system);

      // Tap Dark mode option
      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();

      expect(themeProvider.themeMode, ThemeMode.dark);
      expect(await storage.getThemeMode(), 'dark');

      // Tap Light mode option
      await tester.tap(find.text('Light'));
      await tester.pumpAndSettle();

      expect(themeProvider.themeMode, ThemeMode.light);
      expect(await storage.getThemeMode(), 'light');
    });

    group('Milestone 4.5 Component Polish Widget Tests', () {
      testWidgets('ActiveRideCard renders status timeline and 48dp copy button',
          (WidgetTester tester) async {
        const activeRide = RideModel(
          id: 'ride_active_45',
          rideCode: 'ABU-4501',
          status: 'DRIVER_ASSIGNED',
          pickup: RideLandmarkPoint(name: 'Senate Building', campus: 'SAMARU'),
          destination: RideLandmarkPoint(name: 'North Gate', campus: 'SAMARU'),
          fareAmount: 350.0,
          fareCurrency: 'NGN',
          vehicleCategory: 'TRICYCLE',
          driverInfo: {'name': 'Musa Ibrahim'},
          vehicleInfo: {'plate_number': 'KBL-245-AA'},
          notes: 'Waiting near main steps',
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: ActiveRideCard(
                activeRide: activeRide,
                isCancelling: false,
                onCancelRequested: () {},
                showMap: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Verify timeline stages
        expect(find.text('Requested'), findsOneWidget);
        expect(find.text('Assigned'), findsOneWidget);
        expect(find.text('Arrived'), findsOneWidget);
        expect(find.text('In Progress'), findsOneWidget);

        // 2. Verify driver details and vehicle plate
        expect(find.text('Driver: Musa Ibrahim'), findsOneWidget);
        expect(find.text('Vehicle Plate: KBL-245-AA'), findsOneWidget);
        expect(find.text('Note: "Waiting near main steps"'), findsOneWidget);

        // 3. Verify copy button touch target (minimum 48dp)
        final copyFinder = find.byTooltip('Copy Ride Code');
        expect(copyFinder, findsOneWidget);
        final copySize = tester.getSize(copyFinder);
        expect(copySize.width, greaterThanOrEqualTo(48.0));
        expect(copySize.height, greaterThanOrEqualTo(48.0));
      });

      testWidgets(
          'ActiveRideCard wraps fare and long driver name without overflow on narrow screens',
          (WidgetTester tester) async {
        const activeRide = RideModel(
          id: 'ride_active_narrow',
          rideCode: 'ABU-RIDE-20261211-328C06',
          status: 'DRIVER_ASSIGNED',
          pickup: RideLandmarkPoint(
            name: 'Aliyu Musdafa Hall',
            campus: 'KONGO',
          ),
          destination: RideLandmarkPoint(
            name: 'Faculty of Administration Complex',
            campus: 'KONGO',
          ),
          fareAmount: 240.0,
          fareCurrency: 'NGN',
          vehicleCategory: 'TRICYCLE',
          driverId: 'drv_garba',
          driverInfo: {'name': 'Garba Usman (Driver)'},
          vehicleInfo: {'plate_number': 'ABU-KNG-101'},
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: SingleChildScrollView(
                child: SizedBox(
                  width: 420,
                  child: ActiveRideCard(
                    activeRide: activeRide,
                    isCancelling: false,
                    onCancelRequested: () {},
                    showMap: false,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Fare: ₦240 (TRICYCLE)'), findsOneWidget);
        expect(find.text('Driver: Garba Usman (Driver)'), findsOneWidget);
      });

      testWidgets(
          'LandmarkRouteCard renders swap and clear buttons with >= 48dp targets',
          (WidgetTester tester) async {
        bool swapCalled = false;
        bool clearPickupCalled = false;

        const pickup = LandmarkModel(
          id: 'lm_senate',
          code: 'SENATE',
          name: 'Senate Building',
          campus: 'SAMARU',
          longitude: 7.6534,
          latitude: 11.1523,
        );

        const destination = LandmarkModel(
          id: 'lm_north_gate',
          code: 'NORTH_GATE',
          name: 'North Gate',
          campus: 'SAMARU',
          longitude: 7.6512,
          latitude: 11.1610,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: LandmarkRouteCard(
                campus: 'SAMARU',
                availableLandmarks: const [pickup, destination],
                pickupLandmark: pickup,
                destinationLandmark: destination,
                onPickupSelected: (_) {},
                onDestinationSelected: (_) {},
                onSwapLandmarks: () => swapCalled = true,
                onClearPickup: () => clearPickupCalled = true,
                onClearDestination: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Verify swap button exists, has >= 48dp target, and fires callback
        final swapFinder = find.byTooltip('Swap pickup and destination');
        expect(swapFinder, findsOneWidget);
        final swapSize = tester.getSize(swapFinder);
        expect(swapSize.width, greaterThanOrEqualTo(48.0));
        expect(swapSize.height, greaterThanOrEqualTo(48.0));

        await tester.tap(swapFinder);
        expect(swapCalled, isTrue);

        // 2. Verify clear pickup button exists, has >= 48dp target, and fires callback
        final clearFinder = find.byTooltip('Clear location');
        expect(clearFinder, findsWidgets);
        final clearSize = tester.getSize(clearFinder.first);
        expect(clearSize.width, greaterThanOrEqualTo(48.0));
        expect(clearSize.height, greaterThanOrEqualTo(48.0));

        await tester.tap(clearFinder.first);
        expect(clearPickupCalled, isTrue);
      });

      testWidgets(
          'FareEstimateCard expired state renders Refresh button with >= 48dp target',
          (WidgetTester tester) async {
        bool refreshCalled = false;

        final expiredQuote = QuoteModel(
          id: 'quote_expired_45',
          pickup: const RideLandmarkPoint(name: 'Senate', campus: 'SAMARU'),
          destination:
              const RideLandmarkPoint(name: 'North Gate', campus: 'SAMARU'),
          vehicleCategory: 'TRICYCLE',
          distanceMeters: 1800,
          durationSeconds: 300,
          fareBreakdown: const FareBreakdownModel(
            baseFare: 150,
            distanceFare: 100,
            durationFare: 50,
            minimumFare: 200,
            rawTotal: 300,
            totalFare: 300,
          ),
          priceLockHash: 'hash_expired',
          isExpired: true,
          expiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
          createdAt: DateTime.now().subtract(const Duration(minutes: 6)),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: FareEstimateCard(
                quote: expiredQuote,
                countdownSeconds: 0,
                onRefreshQuote: () => refreshCalled = true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Quote expired. Refresh to update fare.'),
            findsOneWidget);
        final refreshFinder = find.widgetWithText(OutlinedButton, 'Refresh');
        expect(refreshFinder, findsOneWidget);

        final refreshSize = tester.getSize(refreshFinder);
        expect(refreshSize.width, greaterThanOrEqualTo(48.0));
        expect(refreshSize.height, greaterThanOrEqualTo(48.0));

        await tester.tap(refreshFinder);
        expect(refreshCalled, isTrue);
      });
    });
  });
}

class _TestSecureStorage implements ISecureStorageService {
  String? _themeMode;

  @override
  Future<void> saveThemeMode(String mode) async => _themeMode = mode;

  @override
  Future<String?> getThemeMode() async => _themeMode;

  @override
  Future<void> clearAuthSession() async {}

  @override
  Future<String?> getAuthToken() async => null;

  @override
  Future<String?> getUserId() async => null;

  @override
  Future<String?> getUserRole() async => null;

  @override
  Future<bool> hasValidAuthToken() async => false;

  @override
  Future<void> saveAuthToken(String token) async {}

  @override
  Future<void> saveUserId(String userId) async {}

  @override
  Future<void> saveUserRole(String role) async {}

  @override
  Future<void> saveActiveMode(String mode) async {}

  @override
  Future<String?> getActiveMode() async => null;
}
