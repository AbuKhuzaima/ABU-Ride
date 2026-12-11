import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:abu_ride_mobile/core/config/app_config.dart';
import 'package:abu_ride_mobile/core/errors/api_exception.dart';
import 'package:abu_ride_mobile/core/network/api_client.dart';
import 'package:abu_ride_mobile/core/utils/idempotency.dart';
import 'package:abu_ride_mobile/data/repositories/landmark_repository.dart';
import 'package:abu_ride_mobile/data/repositories/quote_repository.dart';
import 'package:abu_ride_mobile/data/repositories/ride_repository.dart';
import 'package:abu_ride_mobile/features/auth/session_manager.dart';
import 'package:abu_ride_mobile/features/passenger/passenger_booking_provider.dart';

import '../unit/api_client_test.dart' show MockSecureStorageService;
import '../unit/secure_storage_test.dart' show MockInMemoryStorageService;

void main() {
  const backendBaseUrl = 'http://127.0.0.1:5000/api/v1';
  const socketBaseUrl = 'http://127.0.0.1:5000';

  group('ABU Ride Live E2E Integration Suite (Local Controlled Backend)', () {
    late http.Client realHttpClient;
    late MockSecureStorageService secureStorage;
    late MockInMemoryStorageService guestStorage;
    late ApiClient apiClient;
    late LandmarkRepository landmarkRepo;
    late QuoteRepository quoteRepo;
    late RideRepository rideRepo;
    late SessionManager sessionManager;
    late PassengerBookingProvider bookingProvider;

    setUp(() {
      realHttpClient = http.Client();
      secureStorage = MockSecureStorageService();
      guestStorage = MockInMemoryStorageService();

      const config = AppConfig(
        apiBaseUrl: backendBaseUrl,
        socketBaseUrl: socketBaseUrl,
      );

      apiClient = ApiClient(
        config: config,
        storageService: secureStorage,
        httpClient: realHttpClient,
      );

      landmarkRepo = LandmarkRepository(apiClient: apiClient);
      quoteRepo = QuoteRepository(apiClient: apiClient);
      rideRepo = RideRepository(
        apiClient: apiClient,
        guestStorage: guestStorage,
      );

      sessionManager = SessionManager(
        apiClient: apiClient,
        storageService: secureStorage,
      );

      bookingProvider = PassengerBookingProvider(
        landmarkRepository: landmarkRepo,
        quoteRepository: quoteRepo,
        rideRepository: rideRepo,
        sessionManager: sessionManager,
      );
    });

    tearDown(() {
      realHttpClient.close();
      bookingProvider.dispose();
      sessionManager.dispose();
    });

    // ------------------------------------------------------------------------
    // 1. Health Endpoint Connectivity
    // ------------------------------------------------------------------------
    test('1. Backend health endpoint is reachable and reports healthy status',
        () async {
      final res = await realHttpClient.get(Uri.parse('$backendBaseUrl/health'));
      expect(res.statusCode, 200);
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      expect(json['status'], 'healthy');
      expect(json['service'], 'ABU Ride API');
    });

    // ------------------------------------------------------------------------
    // 2. Authentication Journey & Session Restoration
    // ------------------------------------------------------------------------
    test(
        '2. Authentication: invalid credentials rejected, valid student signs in',
        () async {
      // 2a. Rejection of invalid credentials
      expect(
        () => sessionManager.login(
          identifier: 'aliyu@abu.edu.ng',
          password: 'IncorrectPassword123!',
        ),
        throwsA(isA<UnauthorizedException>()),
      );

      // 2b. Successful login with seeded student account
      await sessionManager.login(
        identifier: 'aliyu@abu.edu.ng',
        password: 'SecurePass123!',
      );

      expect(sessionManager.isAuthenticated, isTrue);
      expect(sessionManager.currentUser, isNotNull);
      expect(sessionManager.currentUser!.role, 'STUDENT');
      expect(sessionManager.currentUser!.matricNumber, 'U20CS1001');
      expect(sessionManager.activeMode, 'passenger');

      final token = await secureStorage.getAuthToken();
      expect(token, isNotNull);
      expect(token!.isNotEmpty, isTrue);

      // 2c. Session Restoration (Cold start rehydration)
      final restoredSession = SessionManager(
        apiClient: apiClient,
        storageService: secureStorage,
      );
      await restoredSession.restoreSession();

      expect(restoredSession.isAuthenticated, isTrue);
      expect(restoredSession.currentUser!.email, 'aliyu@abu.edu.ng');
      expect(restoredSession.activeMode, 'passenger');
      restoredSession.dispose();
    });

    // ------------------------------------------------------------------------
    // 3. Landmark Discovery, Campus Filtering & Invalid Route Rejection
    // ------------------------------------------------------------------------
    test('3. Landmark discovery correctly filters by campus zone', () async {
      await sessionManager.login(
        identifier: 'aliyu@abu.edu.ng',
        password: 'SecurePass123!',
      );

      // 3a. Samaru landmarks
      final samaruLandmarks = await landmarkRepo.getLandmarks(campus: 'SAMARU');
      expect(samaruLandmarks.isNotEmpty, isTrue);
      for (final lm in samaruLandmarks) {
        expect(lm.campus, 'SAMARU');
      }

      // 3b. Kongo landmarks
      final kongoLandmarks = await landmarkRepo.getLandmarks(campus: 'KONGO');
      expect(kongoLandmarks.isNotEmpty, isTrue);
      for (final lm in kongoLandmarks) {
        expect(lm.campus, 'KONGO');
      }

      // 3c. Client rejects cross-campus landmark pairing
      bookingProvider.setCampus('SAMARU');
      bookingProvider.setPickupLandmark(samaruLandmarks[0]);
      bookingProvider.setDestinationLandmark(kongoLandmarks[0]);

      expect(
        bookingProvider.quoteError,
        contains('must be located on SAMARU campus'),
      );
      expect(bookingProvider.destinationLandmark, isNull);

      // 3d. Client rejects identical pickup and destination
      bookingProvider.setDestinationLandmark(samaruLandmarks[0]);
      expect(
        bookingProvider.quoteError,
        contains('cannot be the same landmark'),
      );
      expect(bookingProvider.destinationLandmark, isNull);
    });

    // ------------------------------------------------------------------------
    // 4. Fare Quoting, Distance, Duration & Motorcycle Policy Restriction
    // ------------------------------------------------------------------------
    test('4. Request TRICYCLE and CAR fare quotes and enforce motorcycle ban',
        () async {
      await sessionManager.login(
        identifier: 'aliyu@abu.edu.ng',
        password: 'SecurePass123!',
      );

      final samaruLandmarks = await landmarkRepo.getLandmarks(campus: 'SAMARU');
      expect(samaruLandmarks.length, greaterThanOrEqualTo(2));

      final pickup = samaruLandmarks[0];
      final destination = samaruLandmarks[1];

      // 4a. TRICYCLE Fare Quote
      final tricycleQuote = await quoteRepo.requestQuote(
        pickupLandmarkId: pickup.id,
        destinationLandmarkId: destination.id,
        vehicleCategory: 'TRICYCLE',
      );

      expect(tricycleQuote.quote.vehicleCategory, 'TRICYCLE');
      expect(tricycleQuote.quote.distanceMeters, 1500);
      expect(tricycleQuote.quote.durationSeconds, 360);
      expect(tricycleQuote.quote.totalFare, 240.0);
      expect(tricycleQuote.quote.priceLockHash.isNotEmpty, isTrue);
      expect(tricycleQuote.quote.isExpired, isFalse);

      // 4b. CAR Fare Quote
      final carQuote = await quoteRepo.requestQuote(
        pickupLandmarkId: pickup.id,
        destinationLandmarkId: destination.id,
        vehicleCategory: 'CAR',
      );

      expect(carQuote.quote.vehicleCategory, 'CAR');
      expect(carQuote.quote.distanceMeters, 1500);
      expect(carQuote.quote.durationSeconds, 360);
      expect(carQuote.quote.totalFare, 470.0);
      expect(carQuote.quote.priceLockHash.isNotEmpty, isTrue);

      // 4c. Motorcycle Policy Restriction (HTTP 422 MOTORCYCLE_SERVICE_DISABLED)
      expect(
        () => quoteRepo.requestQuote(
          pickupLandmarkId: pickup.id,
          destinationLandmarkId: destination.id,
          vehicleCategory: 'MOTORCYCLE',
        ),
        throwsA(
          isA<ApiException>().having(
            (e) => e.code,
            'code',
            'MOTORCYCLE_SERVICE_DISABLED',
          ),
        ),
      );
    });

    // ------------------------------------------------------------------------
    // 5. Complete Booking Lifecycle, Active Ride Recovery & Cancellation
    // ------------------------------------------------------------------------
    test(
        '5. Complete journey: quote -> atomic booking -> recovery -> cancellation',
        () async {
      await sessionManager.login(
        identifier: 'aliyu@abu.edu.ng',
        password: 'SecurePass123!',
      );

      // Ensure no dangling ride from previous test
      await sessionManager.refreshActiveRide();
      if (sessionManager.activeRide != null) {
        await rideRepo.cancelRide(sessionManager.activeRide!.id);
        await sessionManager.refreshActiveRide();
      }
      expect(sessionManager.activeRide, isNull);

      final samaruLandmarks = await landmarkRepo.getLandmarks(campus: 'SAMARU');
      bookingProvider.setPickupLandmark(samaruLandmarks[0]);
      bookingProvider.setDestinationLandmark(samaruLandmarks[1]);
      bookingProvider.setVehicleCategory('TRICYCLE');

      final q = await bookingProvider.requestFareQuote();
      expect(q, isNotNull);
      expect(bookingProvider.currentQuote, isNotNull);
      expect(bookingProvider.quoteCountdownSeconds, greaterThan(0));

      // 5a. Atomic Ride Booking
      final bookedRide = await bookingProvider.bookRide(
        notes: 'Waiting by Faculty Gate',
      );

      expect(bookedRide, isNotNull);
      expect(bookedRide!.status, 'REQUESTING');
      expect(bookedRide.rideCode, startsWith('ABU-RIDE-'));
      expect(bookedRide.fareAmount, 240.0);
      expect(bookedRide.vehicleCategory, 'TRICYCLE');

      // 5b. Active Ride Recovery
      await sessionManager.refreshActiveRide();
      expect(sessionManager.activeRide, isNotNull);
      expect(sessionManager.activeRide!.id, bookedRide.id);

      // 5c. Prevent Concurrent Booking (Active Ride Already Exists)
      final duplicateAttempt = await bookingProvider.bookRide();
      expect(duplicateAttempt, isNull);

      // 5d. Cancel Ride where permitted
      final cancelSuccess = await bookingProvider.cancelActiveRide();
      expect(cancelSuccess, isTrue);

      await sessionManager.refreshActiveRide();
      expect(sessionManager.activeRide, isNull);
    });

    // ------------------------------------------------------------------------
    // 6. Guest Booking, Isolated Credential Persistence & Guest Cancellation
    // ------------------------------------------------------------------------
    test('6. Guest booking: guest token issued, isolated, and verified',
        () async {
      // Clear any authenticated session to verify pure guest mode
      await secureStorage.clearAuthSession();
      await guestStorage.clearGuestBookingSession();

      final samaruLandmarks = await landmarkRepo.getLandmarks(campus: 'SAMARU');

      // 6a. Unauthenticated guest requests fare quote
      final guestQuote = await quoteRepo.requestQuote(
        pickupLandmarkId: samaruLandmarks[0].id,
        destinationLandmarkId: samaruLandmarks[1].id,
        vehicleCategory: 'TRICYCLE',
      );

      expect(guestQuote.guestBookingToken, isNotNull);
      final guestToken = guestQuote.guestBookingToken!;
      expect(guestToken.isNotEmpty, isTrue);

      // 6b. Book ride with guest token
      final idempotencyKey = IdempotencyUtils.generateKey();
      final guestRide = await rideRepo.bookRide(
        quoteId: guestQuote.quote.id,
        idempotencyKey: idempotencyKey,
        guestToken: guestToken,
        passengerName: 'Guest Scholar',
        passengerPhone: '+2348099887766',
      );

      expect(guestRide.id.isNotEmpty, isTrue);
      expect(guestRide.status, 'REQUESTING');

      // 6c. Verify guest credential isolation (SEC-05)
      // SecureStorage (JWT) must remain null; GuestStorage must hold session
      expect(await secureStorage.getAuthToken(), isNull);

      final guestSession = await guestStorage.getGuestBookingSession();
      expect(guestSession, isNotNull);
      expect(guestSession!['ride_id'], guestRide.id);
      expect(guestSession['guest_token'], guestToken);

      // 6d. Unauthorized cancellation attempt without token fails
      expect(
        () => rideRepo.cancelRide(guestRide.id),
        throwsA(isA<ApiException>()),
      );

      // 6e. Cancel guest ride using guest token
      final cancelledRide = await rideRepo.cancelRide(
        guestRide.id,
        reason: 'Guest plans changed',
        guestToken: guestToken,
      );
      expect(cancelledRide.status, 'CANCELLED');
    });
  });
}
