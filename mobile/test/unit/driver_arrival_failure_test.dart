import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:abu_ride_mobile/core/errors/api_exception.dart';
import 'package:abu_ride_mobile/core/location/location_service.dart';
import 'package:abu_ride_mobile/data/models/active_ride_model.dart';
import 'package:abu_ride_mobile/data/models/driver_earnings_model.dart';
import 'package:abu_ride_mobile/data/models/driver_navigation_route_model.dart';
import 'package:abu_ride_mobile/data/models/driver_profile_model.dart';
import 'package:abu_ride_mobile/data/models/user_model.dart';
import 'package:abu_ride_mobile/data/repositories/driver_repository.dart';
import 'package:abu_ride_mobile/features/auth/session_manager.dart';
import 'package:abu_ride_mobile/features/driver/driver_provider.dart';

class MockArrivalDriverRepo implements IDriverRepository {
  bool shouldThrowGeofence = false;
  double reportedDistance = 148.5;

  @override
  Future<DriverProfileModel> getDriverProfile() async =>
      throw UnimplementedError();

  @override
  Future<bool> setAvailability(bool isAvailable) async => isAvailable;

  @override
  Future<List<RideModel>> getAvailableOffers() async => [];

  @override
  Future<RideModel> acceptRide(String rideId) async =>
      throw UnimplementedError();

  @override
  Future<RideModel> reportArrival(
    String rideId, {
    required double latitude,
    required double longitude,
    DateTime? timestamp,
  }) async {
    if (shouldThrowGeofence) {
      throw ApiException(
        message: 'Driver outside arrival radius',
        code: 'ARRIVAL_GEOFENCE_NOT_MET',
        statusCode: 422,
        details: {'calculated_distance_meters': reportedDistance},
      );
    }
    return const RideModel(
      id: 'ride_1',
      status: 'DRIVER_ARRIVED',
      driverId: 'driver_user_1',
      passengerId: 'student_99',
      pickup: RideLandmarkPoint(name: 'Senate Building', campus: 'SAMARU'),
      destination:
          RideLandmarkPoint(name: 'Kashim Ibrahim Library', campus: 'SAMARU'),
      fareAmount: 300,
      fareCurrency: 'NGN',
      vehicleCategory: 'TRICYCLE',
    );
  }

  @override
  Future<void> updateDriverLocation({
    required double latitude,
    required double longitude,
    double? heading,
    double? speed,
    DateTime? timestamp,
  }) async {}

  @override
  Future<DriverNavigationRoute> getNavigationRoute({
    required String rideId,
    required double latitude,
    required double longitude,
  }) async =>
      throw UnimplementedError();

  @override
  Future<RideModel> startTrip(String rideId) async =>
      throw UnimplementedError();

  @override
  Future<RideModel> completeTrip(String rideId) async =>
      throw UnimplementedError();

  @override
  Future<RideModel> cancelTrip(String rideId, {String? reason}) async =>
      throw UnimplementedError();

  @override
  Future<DriverEarningsModel> getEarnings() async => const DriverEarningsModel(
        driverId: 'driver_user_1',
        totalCompletedTrips: 0,
        totalGrossFares: 0.0,
        todayCompletedTrips: 0,
        todayGrossFares: 0.0,
      );

  @override
  Future<List<RideModel>> getTripHistory(
          {int limit = 20, int skip = 0}) async =>
      [];
}

class MockArrivalLocationService implements ILocationService {
  LocationException? exceptionToThrow;
  LocationPoint? pointToReturn;

  @override
  Future<LocationPermissionStatus> checkPermission() async =>
      LocationPermissionStatus.granted;

  @override
  Future<LocationPermissionStatus> requestPermission() async =>
      LocationPermissionStatus.granted;

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPoint> getCurrentLocation({
    Duration timeout = LocationConstants.defaultLocationTimeout,
    double maxAllowedAccuracyMeters =
        LocationConstants.defaultArrivalMaxAccuracyMeters,
    Duration maxAge = LocationConstants.defaultArrivalMaxAge,
  }) async {
    if (exceptionToThrow != null) {
      throw exceptionToThrow!;
    }
    return pointToReturn ??
        LocationPoint(
          latitude: 11.1578,
          longitude: 7.6481,
          accuracy: 10.0,
          timestamp: DateTime.now().toUtc(),
        );
  }

  @override
  Future<bool> openLocationSettings() async => true;

  @override
  Future<bool> openAppSettings() async => true;
}

class FakeArrivalSessionManager extends ChangeNotifier
    implements SessionManager {
  @override
  UserModel? get currentUser => const UserModel(
        id: 'driver_user_1',
        email: 'drv@abu.edu.ng',
        fullName: 'Test Driver',
        role: 'STAFF',
        phone: '08011112222',
        isActive: true,
      );

  @override
  DriverProfileModel? get driverProfile => const DriverProfileModel(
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

  @override
  RideModel? get activeRide => null;

  @override
  Future<RideModel?> refreshActiveRide() async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late MockArrivalDriverRepo mockRepo;
  late MockArrivalLocationService mockLoc;
  late FakeArrivalSessionManager mockSession;
  late DriverProvider provider;

  setUp(() {
    mockRepo = MockArrivalDriverRepo();
    mockLoc = MockArrivalLocationService();
    mockSession = FakeArrivalSessionManager();
    provider = DriverProvider(
      driverRepository: mockRepo,
      sessionManager: mockSession,
      locationService: mockLoc,
    );
  });

  group('DriverProvider Arrival Failure Classification (Milestone 5.2)', () {
    test('Classifies ARRIVAL_GEOFENCE_NOT_MET with calculated distance',
        () async {
      mockRepo.shouldThrowGeofence = true;
      mockRepo.reportedDistance = 148.5;

      final result = await provider.reportArrival('ride_123');

      expect(result, isFalse);
      expect(provider.arrivalFailureType,
          equals(ArrivalFailureType.geofenceNotMet));
      expect(provider.arrivalDistanceMeters, equals(148.5));
      expect(provider.tripActionError,
          contains('outside the 100-metre arrival radius'));
    });

    test('Classifies accuracyTooLow LocationException', () async {
      mockLoc.exceptionToThrow = const LocationException(
        failureType: LocationFailureType.accuracyTooLow,
        message: 'GPS accuracy is too low (±42m, required ≤25m)',
        measuredAccuracy: 42.0,
      );

      final result = await provider.reportArrival('ride_123');

      expect(result, isFalse);
      expect(provider.arrivalFailureType,
          equals(ArrivalFailureType.accuracyTooLow));
      expect(provider.arrivalMeasuredAccuracy, equals(42.0));
      expect(provider.tripActionError, contains('±42m'));
    });

    test('Classifies serviceDisabled LocationException', () async {
      mockLoc.exceptionToThrow = const LocationException(
        failureType: LocationFailureType.serviceDisabled,
        message: 'Location services (GPS) are turned off',
      );

      final result = await provider.reportArrival('ride_123');

      expect(result, isFalse);
      expect(provider.arrivalFailureType,
          equals(ArrivalFailureType.servicesDisabled));
      expect(provider.tripActionError, contains('turned off'));
    });

    test('Classifies permissionDenied LocationException', () async {
      mockLoc.exceptionToThrow = const LocationException(
        failureType: LocationFailureType.permissionDenied,
        message: 'Location permission is required to verify arrival at pickup.',
      );

      final result = await provider.reportArrival('ride_123');

      expect(result, isFalse);
      expect(provider.arrivalFailureType,
          equals(ArrivalFailureType.permissionDenied));
      expect(provider.tripActionError, contains('permission is required'));
    });

    test('Classifies staleLocation LocationException', () async {
      mockLoc.exceptionToThrow = const LocationException(
        failureType: LocationFailureType.staleLocation,
        message: 'Location reading is stale (40s old, maximum allowed 25s)',
      );

      final result = await provider.reportArrival('ride_123');

      expect(result, isFalse);
      expect(provider.arrivalFailureType,
          equals(ArrivalFailureType.staleLocation));
      expect(provider.tripActionError, contains('stale'));
    });

    test('clearTripActionError resets all arrival failure state', () async {
      mockRepo.shouldThrowGeofence = true;
      await provider.reportArrival('ride_123');

      expect(provider.arrivalFailureType,
          equals(ArrivalFailureType.geofenceNotMet));

      provider.clearTripActionError();

      expect(provider.arrivalFailureType, equals(ArrivalFailureType.none));
      expect(provider.arrivalDistanceMeters, isNull);
      expect(provider.arrivalMeasuredAccuracy, isNull);
      expect(provider.tripActionError, isNull);
    });
  });
}
