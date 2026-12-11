import 'package:abu_ride_mobile/core/theme/app_theme.dart';
import 'package:abu_ride_mobile/data/models/active_ride_model.dart';
import 'package:abu_ride_mobile/data/models/landmark_model.dart';
import 'package:abu_ride_mobile/features/driver/driver_provider.dart';
import 'package:abu_ride_mobile/features/driver/presentation/widgets/driver_active_trip_card.dart';
import 'package:abu_ride_mobile/features/passenger/presentation/widgets/active_ride_card.dart';
import 'package:abu_ride_mobile/features/passenger/presentation/widgets/landmark_selector_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Mock driver provider stub for widget tests
class StubDriverProvider extends ChangeNotifier implements DriverProvider {
  @override
  bool get isPerformingTripAction => false;

  @override
  bool get isAcquiringLocation => false;

  @override
  String? get tripActionError => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const pickupPoint = RideLandmarkPoint(
    id: 'lnd_main_gate',
    code: 'LND_MAIN_GATE',
    name: 'Samaru Main Gate',
    campus: 'SAMARU',
    latitude: 11.1610,
    longitude: 7.6435,
    locationType: 'LANDMARK',
    pickupInstructions: 'Waiting at the security shelter layby',
  );

  const destinationPoint = RideLandmarkPoint(
    id: 'lnd_senate',
    code: 'LND_SENATE',
    name: 'Senate Building',
    campus: 'SAMARU',
    latitude: 11.1524,
    longitude: 7.6535,
    locationType: 'LANDMARK',
  );

  const activeRideWithDriver = RideModel(
    id: 'ride_12345678',
    rideCode: 'ABU-7890',
    status: 'DRIVER_ASSIGNED',
    pickup: pickupPoint,
    destination: destinationPoint,
    fareAmount: 300.0,
    fareCurrency: 'NGN',
    vehicleCategory: 'TRICYCLE',
    driverId: 'drv_garba',
    driverInfo: {
      'name': 'Garba Driver',
      'phone': '+2348031234567',
    },
    vehicleInfo: {
      'plate_number': 'KBL-888-AB',
    },
    passenger: {
      'name': 'Amina Passenger',
      'phone': '+2348099998888',
    },
    notes: 'Standing by gate',
  );

  group('Milestone 5.1 Passenger ActiveRideCard Calling & Instructions Tests',
      () {
    testWidgets(
        'renders Call Driver action button with phone number when assigned',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: ActiveRideCard(
              activeRide: activeRideWithDriver,
              isCancelling: false,
              onCancelRequested: () {},
              showMap: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Call Driver (+2348031234567)'), findsOneWidget);
      expect(find.byIcon(Icons.phone), findsOneWidget);
      expect(find.text('Pickup Note: "Waiting at the security shelter layby"'),
          findsOneWidget);
      expect(find.text('Driver: Garba Driver'), findsOneWidget);
      expect(find.text('Vehicle Plate: KBL-888-AB'), findsOneWidget);
    });

    testWidgets(
        'hides Call Driver button when driver phone is not present (unassigned)',
        (WidgetTester tester) async {
      const unassignedRide = RideModel(
        id: 'ride_req_123',
        status: 'REQUESTING',
        pickup: pickupPoint,
        destination: destinationPoint,
        fareAmount: 300.0,
        fareCurrency: 'NGN',
        vehicleCategory: 'TRICYCLE',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: ActiveRideCard(
              activeRide: unassignedRide,
              isCancelling: false,
              onCancelRequested: () {},
              showMap: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.phone), findsNothing);
      expect(find.textContaining('Call Driver'), findsNothing);
    });
  });

  group('Milestone 5.1 DriverActiveTripCard Calling & Instructions Tests', () {
    testWidgets('renders passenger name, phone and Call Passenger button',
        (WidgetTester tester) async {
      final stubDriver = StubDriverProvider();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: SingleChildScrollView(
              child: DriverActiveTripCard(
                activeRide: activeRideWithDriver,
                driverProvider: stubDriver,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Amina Passenger'), findsOneWidget);
      expect(find.text('+2348099998888'), findsOneWidget);
      expect(find.text('Call Passenger (+2348099998888)'), findsOneWidget);
      expect(
          find.textContaining(
              'Pickup Instructions: Waiting at the security shelter layby'),
          findsOneWidget);
    });
  });

  group('Milestone 5.1 LandmarkSelectorSheet Alias & Quick Action Tests', () {
    final sampleLandmarks = [
      const LandmarkModel(
        id: 'lnd_1',
        code: 'LND_SAMARU_MAIN_GATE',
        name: 'Samaru Main Gate (Sokoto Road)',
        campus: 'SAMARU',
        latitude: 11.1610,
        longitude: 7.6435,
        category: 'GATE',
        aliases: ['Main Gate', 'Sokoto Road Gate', 'Front Gate'],
      ),
      const LandmarkModel(
        id: 'lnd_2',
        code: 'LND_SAMARU_SENATE',
        name: 'Senate Building',
        campus: 'SAMARU',
        latitude: 11.1524,
        longitude: 7.6535,
        category: 'ADMIN',
        aliases: ['Senate', 'Administrative Block'],
      ),
    ];

    testWidgets(
        'filters landmarks by alias and shows matched alias in subtitle',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: LandmarkSelectorSheet(
              title: 'Select Pickup Landmark',
              campus: 'SAMARU',
              landmarks: sampleLandmarks,
              onLandmarkSelected: (_) {},
              onLocateMe: () {},
              onChooseOnMap: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify quick action chips
      expect(find.text('Locate Me (GPS)'), findsOneWidget);
      expect(find.text('Choose on Map'), findsOneWidget);

      // Search by alias: "Front Gate"
      await tester.enterText(find.byType(TextField), 'Front Gate');
      await tester.pumpAndSettle();

      expect(find.text('Samaru Main Gate (Sokoto Road)'), findsOneWidget);
      expect(find.text('Senate Building'), findsNothing);
      expect(find.textContaining('alias: "Front Gate"'), findsOneWidget);
    });
  });
}
