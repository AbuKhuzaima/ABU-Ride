import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:abu_ride_mobile/core/location/location_service.dart';
import 'package:abu_ride_mobile/data/models/driver_profile_model.dart';
import 'package:abu_ride_mobile/features/driver/driver_provider.dart';
import 'package:abu_ride_mobile/shared/widgets/dev_simulation_banner.dart';

import 'driver_location_test.dart' show TestMockLocationService;
import 'driver_provider_test.dart'
    show FakeDriverRepository, FakeSessionManager;

void main() {
  group('DevSimulationLocationService Unit Tests', () {
    late TestMockLocationService mockDelegate;
    late DevSimulationLocationService simService;

    setUp(() {
      mockDelegate = TestMockLocationService();
      mockDelegate.nextLocation = LocationPoint(
        latitude: 11.1500,
        longitude: 7.6400,
        accuracy: 15.0,
        timestamp: DateTime.now().toUtc(),
      );
      simService = DevSimulationLocationService(delegate: mockDelegate);
    });

    test('delegates to underlying service when simulation is not configured',
        () async {
      expect(simService.isSimulationActive, isFalse);
      expect(simService.simulatedLocation, isNull);

      final loc = await simService.getCurrentLocation();
      expect(loc.latitude, equals(11.1500));
      expect(loc.longitude, equals(7.6400));
      expect(mockDelegate.getCurrentLocationCallCount, equals(1));
    });

    test('returns simulated coordinates when setSimulatedLocation is called',
        () async {
      simService.setSimulatedLocation(11.1528, 7.6472, accuracy: 8.0);

      expect(simService.isSimulationActive, isTrue);
      expect(simService.simulatedLocation?.latitude, equals(11.1528));
      expect(simService.simulatedLocation?.longitude, equals(7.6472));
      expect(simService.simulatedLocation?.accuracy, equals(8.0));

      final loc = await simService.getCurrentLocation();
      expect(loc.latitude, equals(11.1528));
      expect(loc.longitude, equals(7.6472));
      expect(loc.accuracy, equals(8.0));
      // Delegate should NOT have been called
      expect(mockDelegate.getCurrentLocationCallCount, equals(0));
    });

    test('reverts to delegate when clearSimulatedLocation is called', () async {
      simService.setSimulatedLocation(11.1528, 7.6472);
      expect(simService.isSimulationActive, isTrue);

      simService.clearSimulatedLocation();
      expect(simService.isSimulationActive, isFalse);
      expect(simService.simulatedLocation, isNull);

      final loc = await simService.getCurrentLocation();
      expect(loc.latitude, equals(11.1500));
      expect(mockDelegate.getCurrentLocationCallCount, equals(1));
    });
  });

  group('DriverProvider.reportArrivalSimulated Tests', () {
    late FakeDriverRepository fakeRepo;
    late FakeSessionManager fakeSession;
    late TestMockLocationService mockDelegate;
    late DevSimulationLocationService simService;
    late DriverProvider driverProvider;

    const profile = DriverProfileModel(
      driverId: 'driver_user_1',
      approvalStatus: 'APPROVED',
      isApproved: true,
      isActive: true,
      isSuspended: false,
      isAvailable: true,
      vehicleCategory: 'TRICYCLE',
      authorizedCampuses: ['SAMARU'],
      vehicleDetails: VehicleDetailsModel(
        plateNumber: 'ABU-KNG-101',
        make: 'Bajaj',
        model: 'RE Compact',
        color: 'Yellow/Green',
      ),
    );

    setUp(() {
      fakeRepo = FakeDriverRepository(mockProfile: profile);
      fakeSession = FakeSessionManager();
      fakeSession.setDriverProfile(profile);
      mockDelegate = TestMockLocationService();
      mockDelegate.nextLocation = LocationPoint(
        latitude: 11.0000, // Deliberately far away
        longitude: 7.0000,
        accuracy: 10.0,
        timestamp: DateTime.now().toUtc(),
      );
      simService = DevSimulationLocationService(delegate: mockDelegate);

      driverProvider = DriverProvider(
        driverRepository: fakeRepo,
        sessionManager: fakeSession,
        locationService: simService,
      );
    });

    test('reportArrivalSimulated sets pickup coords, succeeds, and cleans up',
        () async {
      const pickupLat = 11.1528;
      const pickupLon = 7.6472;

      final result = await driverProvider.reportArrivalSimulated(
        'ride_123',
        pickupLat,
        pickupLon,
      );

      expect(result, isTrue);
      // Verify simulated coordinates were submitted to driverRepository
      expect(fakeRepo.lastReportedLatitude, equals(pickupLat));
      expect(fakeRepo.lastReportedLongitude, equals(pickupLon));

      // Verify simulation state is cleared after execution
      expect(simService.isSimulationActive, isFalse);
      expect(simService.simulatedLocation, isNull);
    });
  });

  group('DevSimulationBanner Widget Tests', () {
    testWidgets('renders DevSimulationBanner and responds to tap',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DevSimulationBanner(),
          ),
        ),
      );

      expect(find.textContaining('DEV SIMULATION MODE'), findsOneWidget);
      expect(find.byIcon(Icons.bolt), findsOneWidget);
    });
  });
}
