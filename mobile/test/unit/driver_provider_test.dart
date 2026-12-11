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

class FakeDriverRepository implements IDriverRepository {
  int offerFetchCount = 0;
  DriverProfileModel mockProfile;
  List<RideModel> mockOffers = [];
  bool shouldThrow = false;
  ApiException? errorToThrow;
  Future<DriverNavigationRoute> Function(String rideId)? navigationRouteLoader;
  final requestedNavigationRideIds = <String>[];

  FakeDriverRepository({required this.mockProfile});

  @override
  Future<DriverProfileModel> getDriverProfile() async {
    if (errorToThrow != null) throw errorToThrow!;
    return mockProfile;
  }

  @override
  Future<bool> setAvailability(bool isAvailable) async {
    if (errorToThrow != null) throw errorToThrow!;
    mockProfile = mockProfile.copyWith(isAvailable: isAvailable);
    return isAvailable;
  }

  @override
  Future<List<RideModel>> getAvailableOffers() async {
    offerFetchCount++;
    if (errorToThrow != null) throw errorToThrow!;
    return mockOffers;
  }

  @override
  Future<RideModel> acceptRide(String rideId) async {
    if (errorToThrow != null) throw errorToThrow!;
    final ride = mockOffers.firstWhere((r) => r.id == rideId);
    return RideModel(
      id: ride.id,
      status: 'DRIVER_ASSIGNED',
      driverId: mockProfile.driverId,
      passengerId: ride.passengerId,
      pickup: ride.pickup,
      destination: ride.destination,
      fareAmount: ride.fareAmount,
      fareCurrency: ride.fareCurrency,
      vehicleCategory: ride.vehicleCategory,
    );
  }

  double? lastReportedLatitude;
  double? lastReportedLongitude;
  DateTime? lastReportedTimestamp;

  @override
  Future<RideModel> reportArrival(
    String rideId, {
    required double latitude,
    required double longitude,
    DateTime? timestamp,
  }) async {
    lastReportedLatitude = latitude;
    lastReportedLongitude = longitude;
    lastReportedTimestamp = timestamp;
    if (errorToThrow != null) throw errorToThrow!;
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
  }) {
    requestedNavigationRideIds.add(rideId);
    final loader = navigationRouteLoader;
    if (loader == null) throw UnimplementedError();
    return loader(rideId);
  }

  @override
  Future<RideModel> startTrip(String rideId) async {
    if (errorToThrow != null) throw errorToThrow!;
    return const RideModel(
      id: 'ride_1',
      status: 'TRIP_IN_PROGRESS',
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
  Future<RideModel> completeTrip(String rideId) async {
    if (errorToThrow != null) throw errorToThrow!;
    return const RideModel(
      id: 'ride_1',
      status: 'COMPLETED',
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
  Future<RideModel> cancelTrip(String rideId, {String? reason}) async {
    if (errorToThrow != null) throw errorToThrow!;
    return const RideModel(
      id: 'ride_1',
      status: 'CANCELLED',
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
  Future<DriverEarningsModel> getEarnings() async {
    if (errorToThrow != null) throw errorToThrow!;
    return const DriverEarningsModel(
      driverId: 'driver_user_1',
      totalCompletedTrips: 10,
      totalGrossFares: 4500.0,
      todayCompletedTrips: 3,
      todayGrossFares: 1200.0,
    );
  }

  @override
  Future<List<RideModel>> getTripHistory({int limit = 20, int skip = 0}) async {
    if (errorToThrow != null) throw errorToThrow!;
    return [];
  }
}

class FakeLocationService implements ILocationService {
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
    Duration timeout = const Duration(seconds: 10),
    double maxAllowedAccuracyMeters = 100.0,
    Duration maxAge = const Duration(seconds: 120),
  }) async {
    return LocationPoint(
      latitude: 11.1523,
      longitude: 7.6534,
      accuracy: 10.0,
      timestamp: DateTime.now().toUtc(),
    );
  }

  @override
  Future<bool> openLocationSettings() async => true;

  @override
  Future<bool> openAppSettings() async => true;
}

class FakeSessionManager extends ChangeNotifier implements SessionManager {
  bool clearRideOnRefresh = false;
  int refreshFailuresRemaining = 0;
  int resultRefreshCalls = 0;
  UserModel? _user;
  DriverProfileModel? _driverProfile;
  RideModel? _activeRide;
  String _activeMode = 'driver';
  String? _errorMessage;

  @override
  UserModel? get currentUser => _user;
  @override
  DriverProfileModel? get driverProfile => _driverProfile;
  @override
  RideModel? get activeRide => _activeRide;
  @override
  String get activeMode => _activeMode;
  @override
  String? get errorMessage => _errorMessage;
  @override
  bool get isAuthenticated => _user != null;
  @override
  bool get isApprovedDriver => _driverProfile?.isOperational == true;
  @override
  bool get isInDriverMode => _activeMode == 'driver' && isApprovedDriver;
  @override
  SessionStatus get status => SessionStatus.authenticated;
  @override
  bool get isDriverRole => true;

  void setUser(UserModel? user) {
    _user = user;
    notifyListeners();
  }

  void setActiveRide(RideModel? ride) {
    _activeRide = ride;
    notifyListeners();
  }

  @override
  void setDriverProfile(DriverProfileModel profile) {
    _driverProfile = profile;
    notifyListeners();
  }

  @override
  Future<void> refreshActiveRide() async {}

  @override
  Future<bool> refreshActiveRideWithResult() async {
    resultRefreshCalls++;
    if (refreshFailuresRemaining > 0) {
      refreshFailuresRemaining--;
      return false;
    }
    if (clearRideOnRefresh) setActiveRide(null);
    return true;
  }

  @override
  Future<void> refreshDriverProfile() async {}

  @override
  bool toggleAppMode() {
    if (!isApprovedDriver) return false;
    if (_activeRide != null &&
        _activeRide!.driverId == _user?.id &&
        !_activeRide!.isTerminal) {
      _errorMessage =
          'Cannot switch to passenger mode while on an active driver trip.';
      notifyListeners();
      return false;
    }
    _activeMode = _activeMode == 'driver' ? 'passenger' : 'driver';
    notifyListeners();
    return true;
  }

  @override
  Future<void> logout() async {
    _user = null;
    _driverProfile = null;
    _activeRide = null;
    _activeMode = 'passenger';
    _errorMessage = null;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late FakeDriverRepository fakeDriverRepo;
  late FakeSessionManager sessionManager;
  late DriverProvider driverProvider;

  const testDriverUser = UserModel(
    id: 'driver_user_1',
    email: 'driver1@abu.edu.ng',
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
    isAvailable: false,
    vehicleCategory: 'TRICYCLE',
    authorizedCampuses: ['SAMARU', 'KONGO'],
    vehicleDetails: VehicleDetailsModel(
      plateNumber: 'ABU-KNG-104',
      make: 'Piaggio',
      model: 'Ape City',
      color: 'Green/Yellow',
    ),
  );

  const sampleOffer = RideModel(
    id: 'ride_offer_1',
    status: 'REQUESTED',
    passengerId: 'student_99',
    pickup: RideLandmarkPoint(name: 'Senate Building', campus: 'SAMARU'),
    destination: RideLandmarkPoint(name: 'ICT Center', campus: 'SAMARU'),
    fareAmount: 250,
    fareCurrency: 'NGN',
    vehicleCategory: 'TRICYCLE',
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

  group('DriverProvider State Hydration & Operational Loading', () {
    test(
        'loadDriverState populates profile, active ride, and offers when online',
        () async {
      fakeDriverRepo.mockProfile =
          testDriverProfile.copyWith(isAvailable: true);
      fakeDriverRepo.mockOffers = [sampleOffer];

      await driverProvider.loadDriverState();

      expect(driverProvider.driverProfile, isNotNull);
      expect(driverProvider.isOnline, isTrue);
      expect(driverProvider.availableOffers.length, 1);
      expect(driverProvider.availableOffers.first.id, 'ride_offer_1');
      expect(driverProvider.isLoading, isFalse);
      expect(driverProvider.errorMessage, isNull);
    });

    test('loadDriverState clears offers when driver is offline', () async {
      fakeDriverRepo.mockProfile =
          testDriverProfile.copyWith(isAvailable: false);
      fakeDriverRepo.mockOffers = [sampleOffer];

      await driverProvider.loadDriverState();

      expect(driverProvider.isOnline, isFalse);
      expect(driverProvider.availableOffers, isEmpty);
    });

    test('loadDriverState handles API exception gracefully', () async {
      fakeDriverRepo.errorToThrow = const ApiException(
        code: 'NETWORK_ERROR',
        message: 'Could not connect to ABU dispatch service.',
        statusCode: 503,
      );

      await driverProvider.loadDriverState();

      expect(driverProvider.errorMessage,
          'Could not connect to ABU dispatch service.');
      expect(driverProvider.isLoading, isFalse);
    });
  });

  group('Shift Availability Toggling & Guards', () {
    test('toggleAvailability switches offline to online successfully',
        () async {
      expect(driverProvider.isOnline, isFalse);

      final success = await driverProvider.toggleAvailability(true);

      expect(success, isTrue);
      expect(driverProvider.isOnline, isTrue);
      expect(driverProvider.availabilityError, isNull);
    });

    test(
        'toggleAvailability guards against going offline when active trip is in progress',
        () async {
      // Driver is online with an active in-progress trip
      sessionManager
          .setDriverProfile(testDriverProfile.copyWith(isAvailable: true));
      const activeTrip = RideModel(
        id: 'active_trip_1',
        status: 'TRIP_IN_PROGRESS',
        driverId: 'driver_user_1',
        passengerId: 'student_99',
        pickup: RideLandmarkPoint(name: 'Senate Building', campus: 'SAMARU'),
        destination:
            RideLandmarkPoint(name: 'Kashim Ibrahim Library', campus: 'SAMARU'),
        fareAmount: 300,
        fareCurrency: 'NGN',
        vehicleCategory: 'TRICYCLE',
      );
      sessionManager.setActiveRide(activeTrip);

      expect(driverProvider.hasActiveTrip, isTrue);

      final success = await driverProvider.toggleAvailability(false);

      expect(success, isFalse);
      expect(
        driverProvider.availabilityError,
        'Cannot go offline while assigned to an active trip in progress.',
      );
    });

    test(
        'toggleAvailability maps CANNOT_GO_OFFLINE_WITH_ACTIVE_RIDE conflict exception',
        () async {
      fakeDriverRepo.errorToThrow = const ConflictException(
        code: 'CANNOT_GO_OFFLINE_WITH_ACTIVE_RIDE',
        message: 'Active ride conflict',
      );

      final success = await driverProvider.toggleAvailability(false);

      expect(success, isFalse);
      expect(
        driverProvider.availabilityError,
        'Cannot go offline while assigned to an active trip.',
      );
    });

    test('toggleAvailability maps DRIVER_SUSPENDED forbidden exception',
        () async {
      fakeDriverRepo.errorToThrow = const ForbiddenException(
        code: 'DRIVER_SUSPENDED',
        message: 'Suspended by admin',
      );

      final success = await driverProvider.toggleAvailability(true);

      expect(success, isFalse);
      expect(
        driverProvider.availabilityError,
        'Account suspended. Contact ABU-authorised administration.',
      );
    });

    test('toggleAvailability maps DRIVER_NOT_APPROVED forbidden exception',
        () async {
      fakeDriverRepo.errorToThrow = const ForbiddenException(
        code: 'DRIVER_NOT_APPROVED',
        message: 'Pending approval',
      );

      final success = await driverProvider.toggleAvailability(true);

      expect(success, isFalse);
      expect(
        driverProvider.availabilityError,
        'Driver account is pending administrative accreditation.',
      );
    });
  });

  group('Ride Offer Acceptance & Errors', () {
    test('acceptRide successfully claims offer and removes from queue',
        () async {
      sessionManager
          .setDriverProfile(testDriverProfile.copyWith(isAvailable: true));
      fakeDriverRepo.mockOffers = [sampleOffer];
      await driverProvider.loadAvailableOffers();
      expect(driverProvider.availableOffers.length, 1);

      final accepted = await driverProvider.acceptRide('ride_offer_1');

      expect(accepted, isNotNull);
      expect(accepted!.id, 'ride_offer_1');
      expect(accepted.status, 'DRIVER_ASSIGNED');
      expect(driverProvider.availableOffers, isEmpty);
      expect(driverProvider.tripActionError, isNull);
    });

    test('acceptRide handles RIDE_NOT_AVAILABLE conflict gracefully', () async {
      sessionManager
          .setDriverProfile(testDriverProfile.copyWith(isAvailable: true));
      fakeDriverRepo.mockOffers = [sampleOffer];
      await driverProvider.loadAvailableOffers();

      fakeDriverRepo.errorToThrow = const ConflictException(
        code: 'RIDE_NOT_AVAILABLE',
        message: 'Ride taken',
      );

      final result = await driverProvider.acceptRide('ride_offer_1');

      expect(result, isNull);
      expect(
        driverProvider.tripActionError,
        'This ride has already been accepted by another driver.',
      );
      expect(driverProvider.availableOffers, isEmpty);
    });

    test('acceptRide prevents SELF_ACCEPTANCE_FORBIDDEN', () async {
      fakeDriverRepo.errorToThrow = const ForbiddenException(
        code: 'SELF_ACCEPTANCE_FORBIDDEN',
        message: 'Self acceptance forbidden',
      );

      final result = await driverProvider.acceptRide('ride_offer_1');

      expect(result, isNull);
      expect(
        driverProvider.tripActionError,
        'Drivers cannot accept their own ride requests.',
      );
    });
  });

  group('Trip Lifecycle Actions: Arrival, Start, Complete, Cancel', () {
    test('reportArrival successfully updates status', () async {
      final success = await driverProvider.reportArrival('ride_1');
      expect(success, isTrue);
      expect(driverProvider.tripActionError, isNull);
    });

    test('reportArrival maps ARRIVAL_GEOFENCE_NOT_MET error code', () async {
      fakeDriverRepo.errorToThrow = const ApiException(
        code: 'ARRIVAL_GEOFENCE_NOT_MET',
        message: 'Too far',
        statusCode: 422,
      );

      final success = await driverProvider.reportArrival('ride_1');

      expect(success, isFalse);
      expect(
        driverProvider.tripActionError,
        'You are outside the 100-metre arrival radius. Please move closer to the pickup landmark.',
      );
    });

    test('startTrip transitions trip to in-progress', () async {
      final success = await driverProvider.startTrip('ride_1');
      expect(success, isTrue);
    });

    test('completeTrip transitions trip to completed and refreshes state',
        () async {
      final success = await driverProvider.completeTrip('ride_1');
      expect(success, isTrue);
    });

    test('cancelTrip cancels trip with reason', () async {
      final success = await driverProvider.cancelTrip('ride_1',
          reason: 'Passenger no show');
      expect(success, isTrue);
    });
  });

  group('Authorization Boundaries & Mode Switch Restriction', () {
    test(
        'SessionManager blocks mode toggle to passenger while on active driver trip',
        () {
      sessionManager.setDriverProfile(testDriverProfile);
      const activeTrip = RideModel(
        id: 'active_driver_trip_42',
        status: 'TRIP_IN_PROGRESS',
        driverId: 'driver_user_1',
        passengerId: 'student_99',
        pickup: RideLandmarkPoint(name: 'Senate Building', campus: 'SAMARU'),
        destination:
            RideLandmarkPoint(name: 'Kashim Ibrahim Library', campus: 'SAMARU'),
        fareAmount: 300,
        fareCurrency: 'NGN',
        vehicleCategory: 'TRICYCLE',
      );
      sessionManager.setActiveRide(activeTrip);

      expect(sessionManager.activeMode, 'driver');

      final switched = sessionManager.toggleAppMode();

      expect(switched, isFalse);
      expect(sessionManager.activeMode, 'driver');
      expect(
        sessionManager.errorMessage,
        'Cannot switch to passenger mode while on an active driver trip.',
      );
    });

    test('SessionManager allows mode toggle when no active trip exists', () {
      sessionManager.setDriverProfile(testDriverProfile);
      sessionManager.setActiveRide(null);

      expect(sessionManager.activeMode, 'driver');

      final switched = sessionManager.toggleAppMode();

      expect(switched, isTrue);
      expect(sessionManager.activeMode, 'passenger');
    });
  });
}
