import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:abu_ride_mobile/core/location/location_service.dart';
import 'package:abu_ride_mobile/data/models/active_ride_model.dart';
import 'package:abu_ride_mobile/data/models/driver_navigation_route_model.dart';
import 'package:abu_ride_mobile/data/models/driver_profile_model.dart';
import 'package:abu_ride_mobile/data/models/user_model.dart';
import 'package:abu_ride_mobile/features/driver/driver_provider.dart';
import 'driver_provider_test.dart'
    show FakeDriverRepository, FakeLocationService, FakeSessionManager;

class NavigationTestRepository extends FakeDriverRepository {
  NavigationTestRepository({required super.mockProfile});

  Future<DriverNavigationRoute> Function(String rideId)? routeLoader;
  final requestedRideIds = <String>[];

  @override
  Future<DriverNavigationRoute> getNavigationRoute({
    required String rideId,
    required double latitude,
    required double longitude,
  }) {
    requestedRideIds.add(rideId);
    final loader = routeLoader;
    if (loader == null) throw UnimplementedError();
    return loader(rideId);
  }
}

class NavigationTestLocationService extends FakeLocationService {
  LocationPoint point = LocationPoint(
    latitude: 11.1523,
    longitude: 7.6534,
    accuracy: 10,
    timestamp: DateTime.now().toUtc(),
  );
  LocationException? locationError;

  @override
  Future<LocationPoint> getCurrentLocation({
    Duration timeout = const Duration(seconds: 10),
    double maxAllowedAccuracyMeters = 100,
    Duration maxAge = const Duration(seconds: 120),
  }) async {
    final error = locationError;
    if (error != null) throw error;
    return point;
  }
}

void main() {
  const user = UserModel(
    id: 'driver_user_1',
    email: 'driver@abu.edu.ng',
    fullName: 'Test Driver',
    role: 'DRIVER',
    phone: '+2348000000000',
    isActive: true,
  );
  const profile = DriverProfileModel(
    driverId: 'driver_user_1',
    approvalStatus: 'APPROVED',
    isApproved: true,
    isActive: true,
    isSuspended: false,
    isAvailable: false,
    vehicleCategory: 'TRICYCLE',
    authorizedCampuses: ['SAMARU'],
    vehicleDetails: VehicleDetailsModel(
      plateNumber: 'ABU-001',
      make: 'Test',
      model: 'Tricycle',
      color: 'Green',
    ),
  );

  RideModel ride(String status, {String id = 'ride_navigation_1'}) => RideModel(
        id: id,
        status: status,
        driverId: user.id,
        passengerId: 'passenger_1',
        pickup: const RideLandmarkPoint(
          name: 'Senate Building',
          campus: 'SAMARU',
          latitude: 11.1523,
          longitude: 7.6534,
        ),
        destination: const RideLandmarkPoint(
          name: 'North Gate',
          campus: 'SAMARU',
          latitude: 11.1578,
          longitude: 7.6481,
        ),
        fareAmount: 350,
        fareCurrency: 'NGN',
        vehicleCategory: 'TRICYCLE',
      );

  DriverNavigationRoute navigationRoute(String rideId, String target) =>
      DriverNavigationRoute(
        rideId: rideId,
        target: target,
        targetName: target == 'pickup' ? 'Senate Building' : 'North Gate',
        distanceMeters: 1400,
        durationSeconds: 300,
        points: const [LatLng(11.1523, 7.6534), LatLng(11.1578, 7.6481)],
      );

  late FakeSessionManager session;
  late NavigationTestRepository repository;
  late NavigationTestLocationService locationService;
  late DriverProvider provider;

  setUp(() {
    session = FakeSessionManager()
      ..setUser(user)
      ..setDriverProfile(profile);
    repository = NavigationTestRepository(mockProfile: profile);
    locationService = NavigationTestLocationService();
    provider = DriverProvider(
      driverRepository: repository,
      sessionManager: session,
      locationService: locationService,
    );
  });

  tearDown(() => provider.dispose());

  test('Map GPS acquisition rejects denied and stale readings', () async {
    locationService.locationError = const LocationException(
      failureType: LocationFailureType.permissionDenied,
      message: 'Location permission denied.',
    );
    expect(await provider.refreshMapLocation(), isNull);
    expect(
        provider.mapLocationFailureType, LocationFailureType.permissionDenied);
    expect(provider.mapLocationError, 'Location permission denied.');

    locationService.locationError = null;
    locationService.point = LocationPoint(
      latitude: 11.1523,
      longitude: 7.6534,
      accuracy: 10,
      timestamp: DateTime.now().subtract(const Duration(minutes: 4)),
    );
    expect(await provider.refreshMapLocation(), isNull);
    expect(
        provider.mapLocationError, contains('invalid, inaccurate, or stale'));
  });

  test(
      'Assigned ride routes to pickup then in-progress ride routes to destination',
      () async {
    await provider.refreshMapLocation();
    session.setActiveRide(ride('DRIVER_ASSIGNED'));
    final requestedTargets = <String>[];
    repository.routeLoader = (rideId) async {
      final target =
          session.activeRide!.isDriverAssigned ? 'pickup' : 'destination';
      requestedTargets.add(target);
      return navigationRoute(rideId, target);
    };

    await provider.refreshNavigationRoute(force: true);
    expect(provider.navigationRoute?.target, 'pickup');

    session.setActiveRide(ride('TRIP_IN_PROGRESS'));
    await provider.refreshNavigationRoute(force: true);
    expect(provider.navigationRoute?.target, 'destination');
    expect(requestedTargets, ['pickup', 'destination']);
  });

  test('Arrived, completed, cancelled, and requeued rides clear route state',
      () async {
    await provider.refreshMapLocation();
    session.setActiveRide(ride('DRIVER_ASSIGNED'));
    repository.routeLoader =
        (rideId) async => navigationRoute(rideId, 'pickup');
    await provider.refreshNavigationRoute(force: true);
    expect(provider.navigationRoute, isNotNull);

    session.setActiveRide(ride('DRIVER_ARRIVED'));
    expect(provider.navigationRoute, isNull);
    expect(provider.isLoadingNavigationRoute, isFalse);

    session.setActiveRide(ride('TRIP_IN_PROGRESS'));
    repository.routeLoader =
        (rideId) async => navigationRoute(rideId, 'destination');
    await provider.refreshNavigationRoute(force: true);
    session.setActiveRide(ride('COMPLETED'));
    expect(provider.navigationRoute, isNull);

    session.setActiveRide(ride('DRIVER_ASSIGNED'));
    repository.routeLoader =
        (rideId) async => navigationRoute(rideId, 'pickup');
    await provider.refreshNavigationRoute(force: true);
    expect(provider.navigationRoute, isNotNull);
    session.setActiveRide(null);
    expect(provider.navigationRoute, isNull);
  });

  test('OSRM failure keeps route absent and provides an unavailable message',
      () async {
    await provider.refreshMapLocation();
    session.setActiveRide(ride('DRIVER_ASSIGNED'));
    repository.routeLoader = (_) async =>
        throw const FormatException('Road navigation is unavailable.');

    await provider.refreshNavigationRoute(force: true);

    expect(provider.navigationRoute, isNull);
    expect(provider.navigationError, 'Road navigation is unavailable.');
  });

  test('Outdated route response cannot overwrite a newer ride route', () async {
    await provider.refreshMapLocation();
    final oldResponse = Completer<DriverNavigationRoute>();
    session.setActiveRide(ride('DRIVER_ASSIGNED', id: 'ride_old'));
    repository.routeLoader = (_) => oldResponse.future;
    final oldRequest = provider.refreshNavigationRoute(force: true);

    session.setActiveRide(ride('TRIP_IN_PROGRESS', id: 'ride_current'));
    repository.routeLoader =
        (rideId) async => navigationRoute(rideId, 'destination');
    await provider.refreshNavigationRoute(force: true);
    oldResponse.complete(navigationRoute('ride_old', 'pickup'));
    await oldRequest;

    expect(provider.navigationRoute?.rideId, 'ride_current');
    expect(provider.navigationRoute?.target, 'destination');
  });

  test('Nearby GPS updates do not trigger another route request immediately',
      () async {
    await provider.refreshMapLocation();
    session.setActiveRide(ride('DRIVER_ASSIGNED'));
    repository.routeLoader =
        (rideId) async => navigationRoute(rideId, 'pickup');
    await provider.refreshNavigationRoute(force: true);

    await provider.refreshNavigationRoute();

    expect(repository.requestedRideIds, ['ride_navigation_1']);
  });

  test('Authoritative ride restoration after reconnect recalculates navigation',
      () async {
    await provider.refreshMapLocation();
    repository.routeLoader =
        (rideId) async => navigationRoute(rideId, 'pickup');
    session.setActiveRide(ride('DRIVER_ASSIGNED'));
    await provider.refreshNavigationRoute(force: true);
    session.setActiveRide(null);
    expect(provider.navigationRoute, isNull);

    session.setActiveRide(ride('DRIVER_ASSIGNED'));
    await provider.refreshNavigationRoute(force: true);
    expect(provider.navigationRoute?.rideId, 'ride_navigation_1');
    expect(repository.requestedRideIds, [
      'ride_navigation_1',
      'ride_navigation_1',
    ]);
  });
}
