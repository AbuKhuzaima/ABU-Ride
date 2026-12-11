import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:abu_ride_mobile/core/config/app_config.dart';
import 'package:abu_ride_mobile/core/location/location_service.dart';
import 'package:abu_ride_mobile/core/network/api_client.dart';
import 'package:abu_ride_mobile/data/repositories/driver_repository.dart';
import 'package:abu_ride_mobile/data/repositories/landmark_repository.dart';
import 'package:abu_ride_mobile/data/repositories/quote_repository.dart';
import 'package:abu_ride_mobile/data/repositories/ride_repository.dart';
import 'package:abu_ride_mobile/features/auth/session_manager.dart';
import 'package:abu_ride_mobile/features/driver/driver_provider.dart';
import 'package:abu_ride_mobile/features/passenger/passenger_booking_provider.dart';

import '../unit/api_client_test.dart' show MockSecureStorageService;
import '../unit/secure_storage_test.dart' show MockInMemoryStorageService;

class TestLocationService implements ILocationService {
  LocationPoint? locationToReturn;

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
    final point = locationToReturn ??
        LocationPoint(
          latitude: 11.15780,
          longitude: 7.64810,
          accuracy: 10.0,
          timestamp: DateTime.now().toUtc(),
        );

    if (point.accuracy > maxAllowedAccuracyMeters) {
      throw LocationException(
        failureType: LocationFailureType.accuracyTooLow,
        message:
            'GPS accuracy is too low (±${point.accuracy.toStringAsFixed(0)}m, required ≤${maxAllowedAccuracyMeters.toStringAsFixed(0)}m). Please move to an open area with a clearer view of the sky and try again.',
        measuredAccuracy: point.accuracy,
      );
    }

    if (point.isStale(maxAge: maxAge)) {
      throw LocationException(
        failureType: LocationFailureType.staleLocation,
        message:
            'Location reading is stale (${DateTime.now().toUtc().difference(point.timestamp.toUtc()).inSeconds}s old).',
      );
    }

    return point;
  }

  @override
  Future<bool> openLocationSettings() async => true;

  @override
  Future<bool> openAppSettings() async => true;
}

void main() {
  const backendBaseUrl = 'http://127.0.0.1:5000/api/v1';
  const socketBaseUrl = 'http://127.0.0.1:5000';

  group('ABU Ride - Milestone 4.9: Full Ride Lifecycle E2E Integration Suite',
      () {
    late http.Client realHttpClient;

    // Passenger stack
    late MockSecureStorageService passengerSecureStorage;
    late MockInMemoryStorageService passengerGuestStorage;
    late ApiClient passengerApiClient;
    late LandmarkRepository landmarkRepo;
    late QuoteRepository quoteRepo;
    late RideRepository passengerRideRepo;
    late SessionManager passengerSession;
    late PassengerBookingProvider bookingProvider;

    // Driver stack
    late MockSecureStorageService driverSecureStorage;
    late ApiClient driverApiClient;
    late DriverRepository driverRepo;
    late SessionManager driverSession;
    late TestLocationService testLocationService;
    late DriverProvider driverProvider;

    setUp(() {
      realHttpClient = http.Client();

      const config = AppConfig(
        apiBaseUrl: backendBaseUrl,
        socketBaseUrl: socketBaseUrl,
      );

      // Passenger setup
      passengerSecureStorage = MockSecureStorageService();
      passengerGuestStorage = MockInMemoryStorageService();
      passengerApiClient = ApiClient(
        config: config,
        storageService: passengerSecureStorage,
        httpClient: realHttpClient,
      );
      landmarkRepo = LandmarkRepository(apiClient: passengerApiClient);
      quoteRepo = QuoteRepository(apiClient: passengerApiClient);
      passengerRideRepo = RideRepository(
        apiClient: passengerApiClient,
        guestStorage: passengerGuestStorage,
      );
      passengerSession = SessionManager(
        apiClient: passengerApiClient,
        storageService: passengerSecureStorage,
      );
      bookingProvider = PassengerBookingProvider(
        landmarkRepository: landmarkRepo,
        quoteRepository: quoteRepo,
        rideRepository: passengerRideRepo,
        sessionManager: passengerSession,
      );

      // Driver setup
      driverSecureStorage = MockSecureStorageService();
      driverApiClient = ApiClient(
        config: config,
        storageService: driverSecureStorage,
        httpClient: realHttpClient,
      );
      driverRepo = DriverRepository(apiClient: driverApiClient);
      driverSession = SessionManager(
        apiClient: driverApiClient,
        storageService: driverSecureStorage,
      );
      testLocationService = TestLocationService();
      driverProvider = DriverProvider(
        driverRepository: driverRepo,
        sessionManager: driverSession,
        locationService: testLocationService,
      );
    });

    tearDown(() {
      realHttpClient.close();
      bookingProvider.dispose();
      driverProvider.dispose();
      passengerSession.dispose();
      driverSession.dispose();
    });

    Future<void> cleanSlate() async {
      await passengerSession.login(
        identifier: 'aliyu@abu.edu.ng',
        password: 'SecurePass123!',
      );
      await passengerSession.refreshActiveRide();
      if (passengerSession.activeRide != null &&
          !passengerSession.activeRide!.isTerminal) {
        try {
          await passengerRideRepo.cancelRide(
            passengerSession.activeRide!.id,
            reason: 'Clean slate setup',
          );
        } catch (_) {}
      }

      await driverSession.login(
        identifier: 'garba.driver@abu.edu.ng',
        password: 'DriverPass123!',
      );
      await driverSession.refreshActiveRide();
      if (driverSession.activeRide != null &&
          !driverSession.activeRide!.isTerminal) {
        try {
          await driverRepo.cancelTrip(
            driverSession.activeRide!.id,
            reason: 'Clean slate setup',
          );
        } catch (_) {}
      }

      await driverProvider.toggleAvailability(true);
    }

    test('1. Backend health check for full lifecycle integration suite',
        () async {
      final res = await realHttpClient.get(Uri.parse('$backendBaseUrl/health'));
      expect(res.statusCode, 200);
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      expect(json['status'], 'healthy');
    });

    test(
        '2. Full 17-Step Passenger-Driver Ride Lifecycle: quote -> book -> offer -> accept -> location -> arrive -> start -> complete -> post-ride reset',
        () async {
      await cleanSlate();

      expect(passengerSession.isAuthenticated, isTrue);
      expect(passengerSession.currentUser?.role, 'STUDENT');
      expect(driverSession.isAuthenticated, isTrue);
      expect(driverSession.currentUser?.role, 'DRIVER');
      expect(driverSession.isApprovedDriver, isTrue);
      expect(driverProvider.isOnline, isTrue);

      // Step B: Passenger selects campus landmarks
      final landmarks = await landmarkRepo.getLandmarks(campus: 'SAMARU');
      expect(landmarks.length, greaterThanOrEqualTo(2));
      final pickup = landmarks.firstWhere(
        (l) => l.code == 'LND_SAMARU_NORTH_GATE',
        orElse: () => landmarks[0],
      );
      final destination = landmarks.firstWhere(
        (l) => l.code == 'LND_SAMARU_SENATE',
        orElse: () => landmarks[1],
      );

      bookingProvider.setPickupLandmark(pickup);
      bookingProvider.setDestinationLandmark(destination);
      bookingProvider.setVehicleCategory('TRICYCLE');

      // Step C: Passenger requests fare quote
      final quote = await bookingProvider.requestFareQuote();
      expect(quote, isNotNull);
      expect(quote!.totalFare, greaterThan(0));
      expect(bookingProvider.currentQuote, isNotNull);
      expect(bookingProvider.isQuoteExpired, isFalse);

      // Step D: Passenger confirms booking with idempotency key
      final bookedRide = await bookingProvider.bookRide();
      expect(bookedRide, isNotNull);
      expect(bookedRide!.status, 'REQUESTING');
      final rideId = bookedRide.id;

      // Verify active ride is set on passenger
      await passengerSession.refreshActiveRide();
      expect(passengerSession.activeRide, isNotNull);
      expect(passengerSession.activeRide!.id, rideId);
      expect(passengerSession.activeRide!.isRequesting, isTrue);

      // Step E: Driver queries dispatch offers queue
      await driverProvider.loadAvailableOffers();
      expect(driverProvider.offersError, isNull);
      final matchingOffer = driverProvider.availableOffers.where(
        (o) => o.id == rideId,
      );
      expect(matchingOffer.isNotEmpty, isTrue);

      // Step F: Driver accepts offer
      final acceptedRide = await driverProvider.acceptRide(rideId);
      expect(acceptedRide, isNotNull);
      expect(acceptedRide!.status, 'DRIVER_ASSIGNED');
      expect(acceptedRide.driverId, driverSession.currentUser?.id);

      // Step G: Passenger sees assigned driver details
      await passengerSession.refreshActiveRide();
      final passengerActive = passengerSession.activeRide;
      expect(passengerActive, isNotNull);
      expect(passengerActive!.isDriverAssigned, isTrue);
      expect(passengerActive.driverId, driverSession.currentUser?.id);
      expect(passengerActive.driverName, driverSession.currentUser?.fullName);
      expect(passengerActive.vehiclePlate, isNotEmpty);

      // Step H: Telemetry pipeline is activated
      expect(driverProvider.hasActiveTrip, isTrue);
      expect(driverProvider.isTelemetryActive, isTrue);

      // Step I: Driver reports arrival at pickup with valid GPS (accuracy <= 25m, <= 25s freshness)
      testLocationService.locationToReturn = LocationPoint(
        latitude: 11.15780,
        longitude: 7.64810,
        accuracy: 12.0, // <= 25m threshold
        timestamp: DateTime.now().toUtc().add(const Duration(seconds: 2)),
      );

      final arrived = await driverProvider.reportArrival(rideId);
      expect(arrived, isTrue);
      expect(driverProvider.tripActionError, isNull);
      expect(driverProvider.lastAcquiredLocation?.latitude, 11.15780);

      // Step J: Verify ride transitioned to DRIVER_ARRIVED
      await passengerSession.refreshActiveRide();
      expect(passengerSession.activeRide?.isDriverArrived, isTrue);
      expect(driverProvider.activeRide?.isDriverArrived, isTrue);

      // Step K: Driver starts trip
      final started = await driverProvider.startTrip(rideId);
      expect(started, isTrue);
      expect(driverProvider.tripActionError, isNull);

      // Step L: Verify ride transitioned to TRIP_IN_PROGRESS
      await passengerSession.refreshActiveRide();
      expect(passengerSession.activeRide?.isInProgress, isTrue);
      expect(driverProvider.activeRide?.isInProgress, isTrue);

      // Step M: Driver completes trip at destination
      final completed = await driverProvider.completeTrip(rideId);
      expect(completed, isTrue);
      expect(driverProvider.tripActionError, isNull);

      // Step N: Verify terminal state & post-trip release
      await passengerSession.refreshActiveRide();
      expect(passengerSession.activeRide, isNull);

      await driverSession.refreshActiveRide();
      expect(driverSession.activeRide, isNull);
      expect(driverProvider.hasActiveTrip, isFalse);
      expect(driverProvider.isOnline, isTrue);

      // Step O: Subsequent ride eligibility
      final samaruLandmarks2 =
          await landmarkRepo.getLandmarks(campus: 'SAMARU');
      bookingProvider.setPickupLandmark(samaruLandmarks2[0]);
      bookingProvider.setDestinationLandmark(samaruLandmarks2[1]);
      final newQuote = await bookingProvider.requestFareQuote();
      expect(newQuote, isNotNull);
    });

    test(
        '3. Driver arrival GPS accuracy rejection: readings exceeding arrivalMaxAccuracyMeters are rejected without calling backend',
        () async {
      await cleanSlate();

      // Setup a ride to DRIVER_ASSIGNED
      final landmarks = await landmarkRepo.getLandmarks(campus: 'SAMARU');
      bookingProvider.setPickupLandmark(landmarks[0]);
      bookingProvider.setDestinationLandmark(landmarks[1]);
      await bookingProvider.requestFareQuote();
      final bookedRide = await bookingProvider.bookRide();
      expect(bookedRide, isNotNull);

      final accepted = await driverProvider.acceptRide(bookedRide!.id);
      expect(accepted, isNotNull);

      // Configure location with poor GPS accuracy (> 25m, e.g. 50m)
      testLocationService.locationToReturn = LocationPoint(
        latitude: 11.15780,
        longitude: 7.64810,
        accuracy: 50.0, // Exceeds default 25m threshold
        timestamp: DateTime.now().toUtc().add(const Duration(seconds: 5)),
      );

      final arrivalSuccess = await driverProvider.reportArrival(bookedRide.id);
      expect(arrivalSuccess, isFalse);
      expect(driverProvider.tripActionError, contains('accuracy'));

      // Clean up by cancelling
      await driverProvider.cancelTrip(bookedRide.id, reason: 'Test cleanup');
    });

    test(
        '4. Concurrency: duplicate booking attempt returns null when passenger already has active ride',
        () async {
      await cleanSlate();

      final landmarks = await landmarkRepo.getLandmarks(campus: 'SAMARU');
      bookingProvider.setPickupLandmark(landmarks[0]);
      bookingProvider.setDestinationLandmark(landmarks[1]);
      await bookingProvider.requestFareQuote();
      final ride1 = await bookingProvider.bookRide();
      expect(ride1, isNotNull);

      // Second booking attempt while first is active
      final ride2 = await bookingProvider.bookRide();
      expect(ride2, isNull);
      expect(bookingProvider.bookingError, isNotNull);

      // Clean up by cancelling
      await bookingProvider.cancelActiveRide();
    });
  });
}
