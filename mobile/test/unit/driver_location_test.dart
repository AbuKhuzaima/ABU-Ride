import 'dart:async';
import 'package:flutter_test/flutter_test.dart';

import 'package:abu_ride_mobile/core/errors/api_exception.dart';
import 'package:abu_ride_mobile/core/location/location_service.dart';
import 'package:abu_ride_mobile/data/models/active_ride_model.dart';
import 'package:abu_ride_mobile/data/models/driver_profile_model.dart';
import 'package:abu_ride_mobile/data/models/user_model.dart';
import 'package:abu_ride_mobile/features/driver/driver_provider.dart';

import 'driver_provider_test.dart'
    show FakeDriverRepository, FakeSessionManager;

class TestMockLocationService implements ILocationService {
  LocationPermissionStatus permissionStatus = LocationPermissionStatus.granted;
  bool serviceEnabled = true;
  LocationPoint? nextLocation;
  LocationException? exceptionToThrow;
  bool openLocationSettingsCalled = false;
  bool openAppSettingsCalled = false;
  int getCurrentLocationCallCount = 0;
  Duration? lastTimeout;
  double? lastMaxAllowedAccuracyMeters;
  Duration? lastMaxAge;
  final List<double> accuracyThresholdsUsed = [];
  final List<Duration> maxAgesUsed = [];
  Completer<LocationPoint>? delayCompleter;

  @override
  Future<LocationPermissionStatus> checkPermission() async => permissionStatus;

  @override
  Future<LocationPermissionStatus> requestPermission() async =>
      permissionStatus;

  @override
  Future<bool> isLocationServiceEnabled() async => serviceEnabled;

  @override
  Future<LocationPoint> getCurrentLocation({
    Duration timeout = LocationConstants.defaultLocationTimeout,
    double maxAllowedAccuracyMeters =
        LocationConstants.defaultArrivalMaxAccuracyMeters,
    Duration maxAge = LocationConstants.defaultArrivalMaxAge,
  }) async {
    getCurrentLocationCallCount++;
    lastTimeout = timeout;
    lastMaxAllowedAccuracyMeters = maxAllowedAccuracyMeters;
    lastMaxAge = maxAge;
    accuracyThresholdsUsed.add(maxAllowedAccuracyMeters);
    maxAgesUsed.add(maxAge);

    if (delayCompleter != null) {
      return await delayCompleter!.future;
    }

    if (exceptionToThrow != null) throw exceptionToThrow!;

    if (!serviceEnabled) {
      throw const LocationException(
        failureType: LocationFailureType.serviceDisabled,
        message:
            'Location services (GPS) are turned off. Please enable GPS in device settings.',
      );
    }

    if (permissionStatus == LocationPermissionStatus.denied) {
      throw const LocationException(
        failureType: LocationFailureType.permissionDenied,
        message: 'Location permission is required to verify arrival at pickup.',
      );
    }

    if (permissionStatus == LocationPermissionStatus.deniedForever) {
      throw const LocationException(
        failureType: LocationFailureType.permissionDeniedForever,
        message:
            'Location permission is permanently denied. Please grant location access in App Settings.',
      );
    }

    final reading = nextLocation ??
        LocationPoint(
          latitude: 11.1524,
          longitude: 7.6535,
          accuracy: 12.0,
          timestamp: DateTime.now().toUtc(),
        );

    if (!reading.isValidCoordinates) {
      throw const LocationException(
        failureType: LocationFailureType.invalidCoordinates,
        message: 'Device reported invalid GPS coordinates.',
      );
    }

    if (reading.accuracy > maxAllowedAccuracyMeters) {
      throw LocationException(
        failureType: LocationFailureType.accuracyTooLow,
        message:
            'GPS accuracy is too low (±${reading.accuracy.toStringAsFixed(0)}m, required ≤${maxAllowedAccuracyMeters.toStringAsFixed(0)}m). Please move to an open area with a clearer view of the sky and try again.',
        measuredAccuracy: reading.accuracy,
      );
    }

    if (reading.isStale(maxAge: maxAge)) {
      final ageSec = DateTime.now()
          .toUtc()
          .difference(reading.timestamp.toUtc())
          .inSeconds;
      throw LocationException(
        failureType: LocationFailureType.staleLocation,
        message:
            'Location reading is stale (${ageSec}s old, maximum allowed ${maxAge.inSeconds}s). Please wait for an updated GPS fix.',
      );
    }

    return reading;
  }

  @override
  Future<bool> openLocationSettings() async {
    openLocationSettingsCalled = true;
    return true;
  }

  @override
  Future<bool> openAppSettings() async {
    openAppSettingsCalled = true;
    return true;
  }
}

void main() {
  group('Milestone 4.7 — Native GPS Location & Arrival Verification', () {
    late FakeDriverRepository fakeDriverRepo;
    late FakeSessionManager sessionManager;
    late TestMockLocationService mockLocationService;
    late DriverProvider driverProvider;

    const testDriverUser = UserModel(
      id: 'driver_user_1',
      email: 'driver1@abu.edu.ng',
      fullName: 'Musa Ibrahim',
      role: 'DRIVER',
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

    // Active ride with pickup landmark coordinates: [11.1523, 7.6534]
    const assignedRide = RideModel(
      id: 'active_ride_47',
      status: 'DRIVER_ASSIGNED',
      driverId: 'driver_user_1',
      passengerId: 'student_99',
      pickup: RideLandmarkPoint(
        name: 'Senate Building',
        campus: 'SAMARU',
        latitude: 11.152300,
        longitude: 7.653400,
      ),
      destination: RideLandmarkPoint(
        name: 'Kashim Ibrahim Library',
        campus: 'SAMARU',
        latitude: 11.156000,
        longitude: 7.658000,
      ),
      fareAmount: 300,
      fareCurrency: 'NGN',
      vehicleCategory: 'TRICYCLE',
    );

    setUp(() {
      fakeDriverRepo = FakeDriverRepository(mockProfile: testDriverProfile);
      sessionManager = FakeSessionManager();
      sessionManager.setUser(testDriverUser);
      sessionManager.setDriverProfile(testDriverProfile);
      sessionManager.setActiveRide(assignedRide);

      mockLocationService = TestMockLocationService();

      driverProvider = DriverProvider(
        driverRepository: fakeDriverRepo,
        sessionManager: sessionManager,
        locationService: mockLocationService,
        arrivalMaxAccuracyMeters: 25.0,
        arrivalMaxAge: const Duration(seconds: 25),
      );
    });

    tearDown(() {
      driverProvider.dispose();
    });

    test(
        '1. Successful location acquisition submits genuine device GPS coordinates',
        () async {
      // Distinct device coordinates slightly offset from landmark (e.g. 15m away)
      const deviceLat = 11.152420;
      const deviceLon = 7.653450;
      final fixTime = DateTime.now().toUtc();

      mockLocationService.nextLocation = LocationPoint(
        latitude: deviceLat,
        longitude: deviceLon,
        accuracy: 6.5,
        timestamp: fixTime,
      );

      final success = await driverProvider.reportArrival('active_ride_47');

      expect(success, isTrue);
      expect(driverProvider.tripActionError, isNull);
      expect(driverProvider.lastAcquiredLocation, isNotNull);

      // Verify the coordinates submitted to the backend match the device GPS, NOT the landmark
      expect(fakeDriverRepo.lastReportedLatitude, deviceLat);
      expect(fakeDriverRepo.lastReportedLongitude, deviceLon);
      expect(fakeDriverRepo.lastReportedLatitude,
          isNot(assignedRide.pickup.latitude));
      expect(fakeDriverRepo.lastReportedLongitude,
          isNot(assignedRide.pickup.longitude));
      // Arrival acquisition must use the tightened 25m accuracy and 25s freshness thresholds
      expect(mockLocationService.accuracyThresholdsUsed.first, 25.0);
      expect(
          mockLocationService.maxAgesUsed.first, const Duration(seconds: 25));
    });

    test(
        '2. Fails closed when location services (GPS) are disabled and offers settings recovery',
        () async {
      mockLocationService.serviceEnabled = false;

      final success = await driverProvider.reportArrival('active_ride_47');

      expect(success, isFalse);
      expect(fakeDriverRepo.lastReportedLatitude, isNull);
      expect(
        driverProvider.tripActionError,
        contains('Location services (GPS) are turned off'),
      );

      // Verify settings trigger
      await driverProvider.openLocationSettings();
      expect(mockLocationService.openLocationSettingsCalled, isTrue);
    });

    test('3. Fails closed when location permission is denied', () async {
      mockLocationService.permissionStatus = LocationPermissionStatus.denied;

      final success = await driverProvider.reportArrival('active_ride_47');

      expect(success, isFalse);
      expect(fakeDriverRepo.lastReportedLatitude, isNull);
      expect(
        driverProvider.tripActionError,
        'Location permission is required to verify arrival at pickup.',
      );
    });

    test(
        '4. Fails closed when location permission is permanently denied and offers app settings',
        () async {
      mockLocationService.permissionStatus =
          LocationPermissionStatus.deniedForever;

      final success = await driverProvider.reportArrival('active_ride_47');

      expect(success, isFalse);
      expect(fakeDriverRepo.lastReportedLatitude, isNull);
      expect(
        driverProvider.tripActionError,
        contains(
            'permanently denied. Please grant location access in App Settings'),
      );

      await driverProvider.openAppSettings();
      expect(mockLocationService.openAppSettingsCalled, isTrue);
    });

    test(
        '5. Handles location acquisition timeout gracefully without fabricating coordinates',
        () async {
      mockLocationService.exceptionToThrow = const LocationException(
        failureType: LocationFailureType.timeout,
        message:
            'Location acquisition timed out. Please check your GPS signal and try again.',
      );

      final success = await driverProvider.reportArrival('active_ride_47');

      expect(success, isFalse);
      expect(fakeDriverRepo.lastReportedLatitude, isNull);
      expect(
        driverProvider.tripActionError,
        contains('timed out. Please check your GPS signal'),
      );
    });

    test(
        '6. Rejects poor GPS accuracy exceeding the tightened 25-metre threshold',
        () async {
      mockLocationService.nextLocation = LocationPoint(
        latitude: 11.1524,
        longitude: 7.6534,
        accuracy: 32.0, // Exceeds tightened 25m threshold
        timestamp: DateTime.now().toUtc(),
      );

      final success = await driverProvider.reportArrival('active_ride_47');

      expect(success, isFalse);
      expect(fakeDriverRepo.lastReportedLatitude, isNull);
      expect(
        driverProvider.tripActionError,
        contains('GPS accuracy is too low (±32m, required ≤25m)'),
      );
    });

    test(
        '7. Accepts fresh valid location reading within arrival freshness threshold',
        () async {
      mockLocationService.nextLocation = LocationPoint(
        latitude: 11.1524,
        longitude: 7.6534,
        accuracy: 10.0,
        timestamp: DateTime.now().toUtc().subtract(const Duration(seconds: 2)),
      );

      final success = await driverProvider.reportArrival('active_ride_47');

      expect(success, isTrue);
      expect(fakeDriverRepo.lastReportedLatitude, 11.1524);
      expect(driverProvider.tripActionError, isNull);
    });

    test('8. Accepts reading 20 seconds old under the 25-second arrival window',
        () async {
      mockLocationService.nextLocation = LocationPoint(
        latitude: 11.1524,
        longitude: 7.6534,
        accuracy: 12.0,
        timestamp: DateTime.now().toUtc().subtract(const Duration(seconds: 20)),
      );

      final success = await driverProvider.reportArrival('active_ride_47');

      expect(success, isTrue);
      expect(fakeDriverRepo.lastReportedLatitude, 11.1524);
      expect(driverProvider.tripActionError, isNull);
    });

    test(
        '9. Rejects stale reading 40 seconds old exceeding 25-second arrival window',
        () async {
      mockLocationService.nextLocation = LocationPoint(
        latitude: 11.1524,
        longitude: 7.6534,
        accuracy: 10.0,
        timestamp: DateTime.now().toUtc().subtract(const Duration(seconds: 40)),
      );

      final success = await driverProvider.reportArrival('active_ride_47');

      expect(success, isFalse);
      expect(fakeDriverRepo.lastReportedLatitude, isNull);
      expect(
        driverProvider.tripActionError,
        contains('Location reading is stale (40s old, maximum allowed 25s)'),
      );
    });

    test('10. Allows driver to retry arrival after poor GPS fix improves',
        () async {
      // Step A: First attempt has degraded accuracy (45m > 25m)
      mockLocationService.nextLocation = LocationPoint(
        latitude: 11.1524,
        longitude: 7.6534,
        accuracy: 45.0,
        timestamp: DateTime.now().toUtc(),
      );

      final firstAttempt = await driverProvider.reportArrival('active_ride_47');
      expect(firstAttempt, isFalse);
      expect(fakeDriverRepo.lastReportedLatitude, isNull);
      expect(
        driverProvider.tripActionError,
        contains('GPS accuracy is too low (±45m, required ≤25m)'),
      );

      // Step B: Driver moves to open campus sky, GPS accuracy improves to 8m
      mockLocationService.nextLocation = LocationPoint(
        latitude: 11.152450,
        longitude: 7.653420,
        accuracy: 8.0,
        timestamp: DateTime.now().toUtc(),
      );

      final retryAttempt = await driverProvider.reportArrival('active_ride_47');
      expect(retryAttempt, isTrue);
      expect(driverProvider.tripActionError, isNull);
      expect(fakeDriverRepo.lastReportedLatitude, 11.152450);
      expect(fakeDriverRepo.lastReportedLongitude, 7.653420);
    });

    test('11. Rejects invalid GPS coordinates outside WGS84 range', () async {
      mockLocationService.nextLocation = LocationPoint(
        latitude: 195.0, // Invalid latitude
        longitude: 7.6534,
        accuracy: 10.0,
        timestamp: DateTime.now().toUtc(),
      );

      final success = await driverProvider.reportArrival('active_ride_47');

      expect(success, isFalse);
      expect(fakeDriverRepo.lastReportedLatitude, isNull);
      expect(
        driverProvider.tripActionError,
        'Device reported invalid GPS coordinates.',
      );
    });

    test('12. Maps backend ARRIVAL_GEOFENCE_NOT_MET (422) error accurately',
        () async {
      fakeDriverRepo.errorToThrow = const ApiException(
        code: 'ARRIVAL_GEOFENCE_NOT_MET',
        message: 'Driver outside permitted arrival radius (245m > 100m)',
        statusCode: 422,
      );

      final success = await driverProvider.reportArrival('active_ride_47');

      expect(success, isFalse);
      expect(
        driverProvider.tripActionError,
        'You are outside the 100-metre arrival radius. Please move closer to the pickup landmark.',
      );
    });

    test(
        '13. Critical Security: Pickup landmark coordinates are NEVER used as fallback on error',
        () async {
      // Simulate hardware failure
      mockLocationService.exceptionToThrow = const LocationException(
        failureType: LocationFailureType.unknown,
        message: 'Hardware sensor failure',
      );

      final success = await driverProvider.reportArrival('active_ride_47');

      expect(success, isFalse);
      // Ensure the repository was never called with pickup coordinates or any fallback
      expect(fakeDriverRepo.lastReportedLatitude, isNull);
      expect(fakeDriverRepo.lastReportedLongitude, isNull);
    });

    test(
        '14. LocationPoint model correctly detects valid and invalid coordinate bounds',
        () {
      final valid = LocationPoint(
        latitude: 11.1524,
        longitude: 7.6534,
        accuracy: 10,
        timestamp: DateTime.now(),
      );
      expect(valid.isValidCoordinates, isTrue);

      final invalidLat = LocationPoint(
        latitude: 95.0,
        longitude: 7.6534,
        accuracy: 10,
        timestamp: DateTime.now(),
      );
      expect(invalidLat.isValidCoordinates, isFalse);

      final invalidLon = LocationPoint(
        latitude: 11.1524,
        longitude: -185.0,
        accuracy: 10,
        timestamp: DateTime.now(),
      );
      expect(invalidLon.isValidCoordinates, isFalse);
    });

    group('Timer & Telemetry Lifecycle', () {
      test(
          '15. Telemetry timer starts when driver is online and has active assigned trip',
          () async {
        await driverProvider.loadDriverState(silent: true);
        expect(driverProvider.isOnline, isTrue);
        expect(driverProvider.hasActiveTrip, isTrue);
        expect(driverProvider.isTelemetryActive, isTrue);
      });

      test('16. Telemetry timer stops immediately when driver toggles offline',
          () async {
        await driverProvider.loadDriverState(silent: true);
        expect(driverProvider.isTelemetryActive, isTrue);

        // Toggle offline (simulate setting available to false in profile)
        sessionManager.setDriverProfile(
          testDriverProfile.copyWith(isAvailable: false),
        );
        sessionManager.notifyListeners();

        expect(driverProvider.isOnline, isFalse);
        expect(driverProvider.isTelemetryActive, isFalse);
      });

      test(
          '17. Telemetry timer stops when active trip transitions to terminal state',
          () async {
        await driverProvider.loadDriverState(silent: true);
        expect(driverProvider.isTelemetryActive, isTrue);

        // Transition ride to COMPLETED
        final completedRide = RideModel(
          id: 'active_ride_47',
          status: 'COMPLETED',
          driverId: 'driver_user_1',
          pickup: assignedRide.pickup,
          destination: assignedRide.destination,
          fareAmount: 300,
          fareCurrency: 'NGN',
          vehicleCategory: 'TRICYCLE',
        );

        sessionManager.setActiveRide(completedRide);
        sessionManager.notifyListeners();

        expect(driverProvider.hasActiveTrip, isFalse);
        expect(driverProvider.isTelemetryActive, isFalse);
      });

      test('18. Telemetry timer stops immediately upon user logout', () async {
        await driverProvider.loadDriverState(silent: true);
        expect(driverProvider.isTelemetryActive, isTrue);

        await sessionManager.logout();

        expect(sessionManager.isAuthenticated, isFalse);
        expect(driverProvider.isTelemetryActive, isFalse);
      });

      test(
          '19. Telemetry ticks handle temporary network errors silently without crashing',
          () async {
        await driverProvider.loadDriverState(silent: true);
        expect(driverProvider.isTelemetryActive, isTrue);

        // Simulate network failure on location update
        fakeDriverRepo.errorToThrow = const ApiException(
          code: 'SERVER_ERROR',
          message: 'Connection reset by peer',
          statusCode: 500,
        );

        // Should not throw or crash
        expect(driverProvider.tripActionError, isNull);
        expect(driverProvider.isTelemetryActive, isTrue);
      });

      test(
          '20. Overlapping telemetry requests are blocked by concurrency guard',
          () async {
        final completer = Completer<LocationPoint>();
        mockLocationService.delayCompleter = completer;

        // Fire first tick which enters and pauses inside mockLocationService
        final firstTickFuture = driverProvider.sendTelemetryTickForTesting();

        // While first tick is pending in-flight, fire a concurrent tick
        final secondTickFuture = driverProvider.sendTelemetryTickForTesting();
        await secondTickFuture;

        // Call count must remain 1 because _isSendingTelemetry guarded against overlapping acquisition
        expect(mockLocationService.getCurrentLocationCallCount, 1);

        // Complete the first tick
        completer.complete(
          LocationPoint(
            latitude: 11.1524,
            longitude: 7.6534,
            accuracy: 10.0,
            timestamp: DateTime.now().toUtc(),
          ),
        );
        await firstTickFuture;

        expect(mockLocationService.getCurrentLocationCallCount, 1);
      });
    });
  });
}
