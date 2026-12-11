import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:abu_ride_mobile/core/config/app_config.dart';
import 'package:abu_ride_mobile/core/errors/api_exception.dart';
import 'package:abu_ride_mobile/core/network/api_client.dart';
import 'package:abu_ride_mobile/data/models/active_ride_model.dart';
import 'package:abu_ride_mobile/data/models/landmark_model.dart';
import 'package:abu_ride_mobile/data/models/quote_model.dart';
import 'package:abu_ride_mobile/data/repositories/landmark_repository.dart';
import 'package:abu_ride_mobile/data/repositories/quote_repository.dart';
import 'package:abu_ride_mobile/data/repositories/ride_repository.dart';
import 'package:abu_ride_mobile/features/auth/session_manager.dart';
import 'package:abu_ride_mobile/features/passenger/passenger_booking_provider.dart';

import 'api_client_test.dart' show MockSecureStorageService;

class FakeLandmarkRepository implements ILandmarkRepository {
  List<LandmarkModel> mockLandmarks = [];
  bool shouldThrow = false;
  final List<String?> requestedCampuses = [];
  Future<List<LandmarkModel>> Function(String? campus)? landmarksLoader;

  @override
  Future<List<LandmarkModel>> getLandmarks(
      {String? campus, String isActive = 'true', String? searchQuery}) async {
    requestedCampuses.add(campus);
    if (shouldThrow) throw const NetworkException(message: 'Network error');
    if (landmarksLoader != null) return landmarksLoader!(campus);
    return mockLandmarks.where((lm) {
      if (campus != null && lm.campus != campus) return false;
      if (searchQuery != null && searchQuery.isNotEmpty) {
        final q = searchQuery.toLowerCase();
        final matchesName = lm.name.toLowerCase().contains(q);
        final matchesCode = lm.code.toLowerCase().contains(q);
        final matchesAlias = lm.aliases.any((a) => a.toLowerCase().contains(q));
        if (!matchesName && !matchesCode && !matchesAlias) return false;
      }
      return true;
    }).toList();
  }

  @override
  Future<LandmarkModel> getLandmark(String identifier) async {
    return mockLandmarks
        .firstWhere((lm) => lm.id == identifier || lm.code == identifier);
  }
}

class FakeQuoteRepository implements IQuoteRepository {
  QuoteModel? nextQuote;
  Exception? errorToThrow;

  @override
  Future<QuoteResponseModel> requestQuote({
    String? pickupLandmarkId,
    String? destinationLandmarkId,
    Map<String, dynamic>? pickupLocation,
    Map<String, dynamic>? destinationLocation,
    required String vehicleCategory,
  }) async {
    if (errorToThrow != null) throw errorToThrow!;
    return QuoteResponseModel(
      message: 'Fare quote generated.',
      quote: nextQuote!,
    );
  }

  @override
  Future<QuoteModel> getQuote(String quoteId) async {
    return nextQuote!;
  }
}

class FakeRideRepository implements IRideRepository {
  RideModel? bookedRide;
  Exception? errorToThrow;
  String? lastIdempotencyKey;
  final List<String> recordedIdempotencyKeys = [];
  int bookRideCallCount = 0;

  @override
  Future<RideModel> bookRide({
    required String quoteId,
    required String idempotencyKey,
    String? notes,
    String? pickupInstructions,
    String? guestToken,
    String? passengerName,
    String? passengerPhone,
  }) async {
    bookRideCallCount++;
    lastIdempotencyKey = idempotencyKey;
    recordedIdempotencyKeys.add(idempotencyKey);
    if (errorToThrow != null) {
      final err = errorToThrow!;
      errorToThrow = null;
      throw err;
    }
    return bookedRide!;
  }

  @override
  Future<RideModel> getRideDetails(String rideId, {String? guestToken}) async {
    return bookedRide!;
  }

  @override
  Future<RideModel> cancelRide(String rideId,
      {String? reason, String? guestToken}) async {
    if (errorToThrow != null) throw errorToThrow!;
    return bookedRide!;
  }

  @override
  Future<List<RideModel>> getRideHistory({
    String? role,
    int limit = 20,
    int skip = 0,
    String? guestToken,
  }) async {
    if (bookedRide != null) return [bookedRide!];
    return [];
  }

  @override
  Future<Map<String, dynamic>> submitRating({
    required String rideId,
    required int stars,
    String? feedback,
  }) async {
    return {
      'message': 'Rating submitted successfully.',
      'rating': {'stars': stars, 'feedback': feedback},
    };
  }
}

void main() {
  group('PassengerBookingProvider [State Management & Flow Tests]', () {
    late FakeLandmarkRepository fakeLandmarkRepo;
    late FakeQuoteRepository fakeQuoteRepo;
    late FakeRideRepository fakeRideRepo;
    late SessionManager sessionManager;
    late PassengerBookingProvider provider;

    const samaruLm1 = LandmarkModel(
      id: 'lm_samaru_1',
      code: 'SENATE',
      name: 'Senate Building',
      campus: 'SAMARU',
      longitude: 7.6534,
      latitude: 11.1523,
    );
    const samaruLm2 = LandmarkModel(
      id: 'lm_samaru_2',
      code: 'NORTH_GATE',
      name: 'North Gate',
      campus: 'SAMARU',
      longitude: 7.6481,
      latitude: 11.1578,
    );
    const kongoLm1 = LandmarkModel(
      id: 'lm_kongo_1',
      code: 'KONGO_GATE',
      name: 'Kongo Main Gate',
      campus: 'KONGO',
      longitude: 7.7123,
      latitude: 11.0789,
    );

    setUp(() {
      fakeLandmarkRepo = FakeLandmarkRepository();
      fakeLandmarkRepo.mockLandmarks = [samaruLm1, samaruLm2, kongoLm1];
      fakeQuoteRepo = FakeQuoteRepository();
      fakeRideRepo = FakeRideRepository();

      const config = AppConfig(
        apiBaseUrl: 'http://localhost:5000/api/v1',
        socketBaseUrl: 'http://localhost:5000',
      );
      final storage = MockSecureStorageService();
      final apiClient = ApiClient(config: config, storageService: storage);
      sessionManager =
          SessionManager(apiClient: apiClient, storageService: storage);

      provider = PassengerBookingProvider(
        landmarkRepository: fakeLandmarkRepo,
        quoteRepository: fakeQuoteRepo,
        rideRepository: fakeRideRepo,
        sessionManager: sessionManager,
      );
    });

    test('Initial state defaults to Samaru and Tricycle', () {
      expect(provider.selectedCampus, 'SAMARU');
      expect(provider.selectedVehicleCategory, 'TRICYCLE');
      expect(provider.pickupLandmark, isNull);
      expect(provider.destinationLandmark, isNull);
      expect(provider.currentQuote, isNull);
      expect(provider.canRequestQuote, isFalse);
    });

    test('Initial load fetches Samaru landmarks and reopening reuses them',
        () async {
      await provider.loadLandmarks();
      expect(fakeLandmarkRepo.requestedCampuses, ['SAMARU']);
      expect(provider.availableLandmarks.map((lm) => lm.campus),
          everyElement('SAMARU'));

      await provider.loadLandmarks();
      expect(fakeLandmarkRepo.requestedCampuses, ['SAMARU']);
    });

    test('Initial Kongo selection loads only Kongo landmarks', () async {
      provider.setCampus('KONGO');
      await provider.loadLandmarks();

      expect(fakeLandmarkRepo.requestedCampuses, ['KONGO']);
      expect(provider.availableLandmarks.map((lm) => lm.campus),
          everyElement('KONGO'));
    });

    test('Switching campuses selects the matching landmark list', () async {
      await provider.loadLandmarks();
      expect(provider.availableLandmarks.map((lm) => lm.campus),
          everyElement('SAMARU'));

      provider.setCampus('KONGO');
      await provider.loadLandmarks();
      expect(provider.availableLandmarks.map((lm) => lm.campus),
          everyElement('KONGO'));

      provider.setCampus('SAMARU');
      expect(provider.availableLandmarks.map((lm) => lm.campus),
          everyElement('SAMARU'));
      expect(fakeLandmarkRepo.requestedCampuses, ['SAMARU', 'KONGO']);
    });

    test('Slow response from prior campus cannot replace active campus list',
        () async {
      final samaruResponse = Completer<List<LandmarkModel>>();
      final kongoResponse = Completer<List<LandmarkModel>>();
      fakeLandmarkRepo.landmarksLoader = (campus) =>
          campus == 'SAMARU' ? samaruResponse.future : kongoResponse.future;

      final samaruRequest = provider.loadLandmarks();
      provider.setCampus('KONGO');
      final kongoRequest = provider.loadLandmarks();
      kongoResponse.complete([kongoLm1]);
      await kongoRequest;
      samaruResponse.complete([samaruLm1]);
      await samaruRequest;

      expect(provider.selectedCampus, 'KONGO');
      expect(provider.availableLandmarks, [kongoLm1]);
    });

    test('Changing campus clears selections and invalidates previous quote',
        () async {
      provider.setPickupLandmark(samaruLm1);
      expect(provider.pickupLandmark, equals(samaruLm1));

      // Switch to Kongo
      provider.setCampus('KONGO');
      expect(provider.selectedCampus, 'KONGO');
      expect(provider.pickupLandmark, isNull);
      expect(provider.destinationLandmark, isNull);
      expect(provider.currentQuote, isNull);
    });

    test('Selecting identical pickup and destination is rejected', () {
      provider.setPickupLandmark(samaruLm1);
      provider.setDestinationLandmark(samaruLm1);

      expect(provider.destinationLandmark, isNull);
      expect(provider.quoteError, contains('cannot be the same landmark'));
      expect(provider.canRequestQuote, isFalse);
    });

    test('Selecting Motorcycle triggers neutral currently unavailable warning',
        () {
      provider.setVehicleCategory('MOTORCYCLE');

      expect(provider.selectedVehicleCategory, isNot('MOTORCYCLE'));
      expect(provider.quoteError, contains('currently unavailable'));
    });

    test('Requesting quote updates currentQuote and starts countdown',
        () async {
      final quote = QuoteModel(
        id: 'q_123',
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
        priceLockHash: 'hash_xyz',
        isExpired: false,
        expiresAt: DateTime.now().add(const Duration(minutes: 5)),
        createdAt: DateTime.now(),
      );
      fakeQuoteRepo.nextQuote = quote;

      provider.setPickupLandmark(samaruLm1);
      provider.setDestinationLandmark(samaruLm2);

      await provider.requestFareQuote();

      expect(provider.currentQuote, isNotNull);
      expect(provider.currentQuote!.totalFare, 300.0);
      expect(provider.quoteCountdownSeconds, greaterThan(0));
      expect(provider.canBookRide, isTrue);
    });

    test('Booking ride executes repository and clears quote on success',
        () async {
      final quote = QuoteModel(
        id: 'q_123',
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
        priceLockHash: 'hash_xyz',
        isExpired: false,
        expiresAt: DateTime.now().add(const Duration(minutes: 5)),
        createdAt: DateTime.now(),
      );
      fakeQuoteRepo.nextQuote = quote;

      provider.setPickupLandmark(samaruLm1);
      provider.setDestinationLandmark(samaruLm2);
      await provider.requestFareQuote();

      const bookedRide = RideModel(
        id: 'ride_999',
        rideCode: 'ABU-RIDE-20261030-999',
        status: 'REQUESTING',
        pickup: RideLandmarkPoint(name: 'Senate', campus: 'SAMARU'),
        destination: RideLandmarkPoint(name: 'North Gate', campus: 'SAMARU'),
        fareAmount: 300.0,
        fareCurrency: 'NGN',
        vehicleCategory: 'TRICYCLE',
      );
      fakeRideRepo.bookedRide = bookedRide;

      final result = await provider.bookRide(notes: 'Gate 2');

      expect(result, isNotNull);
      expect(result!.id, 'ride_999');
      expect(provider.lastBookedRide, equals(bookedRide));
      expect(provider.currentQuote, isNull); // Quote consumed
      expect(fakeRideRepo.lastIdempotencyKey, isNotNull);
      expect(fakeRideRepo.lastIdempotencyKey, startsWith('abu_idemp_'));
    });

    test(
        'Booking failure on ACTIVE_RIDE_ALREADY_EXISTS handles conflict gracefully',
        () async {
      final quote = QuoteModel(
        id: 'q_123',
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
        priceLockHash: 'hash_xyz',
        isExpired: false,
        expiresAt: DateTime.now().add(const Duration(minutes: 5)),
        createdAt: DateTime.now(),
      );
      fakeQuoteRepo.nextQuote = quote;
      provider.setPickupLandmark(samaruLm1);
      provider.setDestinationLandmark(samaruLm2);
      await provider.requestFareQuote();

      fakeRideRepo.errorToThrow = const ConflictException(
        message: 'Passenger already has an active ride in progress.',
        code: 'ACTIVE_RIDE_ALREADY_EXISTS',
      );

      final result = await provider.bookRide();

      expect(result, isNull);
      expect(provider.bookingError, contains('already have an active trip'));
    });

    test(
        'Retrying the same uncertain booking request reuses its original idempotency key',
        () async {
      final quote = QuoteModel(
        id: 'q_retry_101',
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
        priceLockHash: 'hash_xyz',
        isExpired: false,
        expiresAt: DateTime.now().add(const Duration(minutes: 5)),
        createdAt: DateTime.now(),
      );
      fakeQuoteRepo.nextQuote = quote;
      provider.setPickupLandmark(samaruLm1);
      provider.setDestinationLandmark(samaruLm2);
      await provider.requestFareQuote();

      const bookedRide = RideModel(
        id: 'ride_retry_success',
        status: 'REQUESTING',
        pickup: RideLandmarkPoint(name: 'Senate', campus: 'SAMARU'),
        destination: RideLandmarkPoint(name: 'North Gate', campus: 'SAMARU'),
        fareAmount: 300.0,
        fareCurrency: 'NGN',
        vehicleCategory: 'TRICYCLE',
      );
      fakeRideRepo.bookedRide = bookedRide;

      // 1. First attempt fails due to simulated network timeout
      fakeRideRepo.errorToThrow = const NetworkException(
        message: 'Connection timed out while booking.',
        code: 'TIMEOUT_ERROR',
      );
      final firstAttempt = await provider.bookRide();
      expect(firstAttempt, isNull);
      expect(provider.bookingError, contains('timed out'));
      expect(fakeRideRepo.bookRideCallCount, 1);
      final firstKey = fakeRideRepo.lastIdempotencyKey;
      expect(firstKey, isNotNull);
      expect(firstKey, startsWith('abu_idemp_'));

      // Key must be retained on the provider for uncertain retry
      expect(provider.currentIdempotencyKey, equals(firstKey));

      // 2. Retry succeeds without regenerating a new key
      final retryAttempt = await provider.bookRide();
      expect(retryAttempt, isNotNull);
      expect(retryAttempt!.id, 'ride_retry_success');
      expect(fakeRideRepo.bookRideCallCount, 2);

      // Verify repository was called both times with the EXACT same idempotency key
      expect(fakeRideRepo.recordedIdempotencyKeys.length, 2);
      expect(
        fakeRideRepo.recordedIdempotencyKeys[0],
        equals(fakeRideRepo.recordedIdempotencyKeys[1]),
      );
    });

    test('A distinct booking receives a new idempotency key', () async {
      // 1. First Quote & Booking
      final quote1 = QuoteModel(
        id: 'q_distinct_1',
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
        priceLockHash: 'hash_1',
        isExpired: false,
        expiresAt: DateTime.now().add(const Duration(minutes: 5)),
        createdAt: DateTime.now(),
      );
      fakeQuoteRepo.nextQuote = quote1;
      provider.setPickupLandmark(samaruLm1);
      provider.setDestinationLandmark(samaruLm2);
      await provider.requestFareQuote();

      fakeRideRepo.bookedRide = const RideModel(
        id: 'ride_1',
        status: 'REQUESTING',
        pickup: RideLandmarkPoint(name: 'Senate', campus: 'SAMARU'),
        destination: RideLandmarkPoint(name: 'North Gate', campus: 'SAMARU'),
        fareAmount: 300.0,
        fareCurrency: 'NGN',
        vehicleCategory: 'TRICYCLE',
      );
      await provider.bookRide();
      final key1 = fakeRideRepo.recordedIdempotencyKeys.last;

      // 2. Second Quote (Different Landmark / Quote ID)
      final quote2 = QuoteModel(
        id: 'q_distinct_2',
        pickup: const RideLandmarkPoint(name: 'North Gate', campus: 'SAMARU'),
        destination: const RideLandmarkPoint(name: 'Senate', campus: 'SAMARU'),
        vehicleCategory: 'CAR',
        distanceMeters: 1800,
        durationSeconds: 300,
        fareBreakdown: const FareBreakdownModel(
          baseFare: 200,
          distanceFare: 150,
          durationFare: 50,
          minimumFare: 250,
          rawTotal: 400,
          totalFare: 400,
        ),
        priceLockHash: 'hash_2',
        isExpired: false,
        expiresAt: DateTime.now().add(const Duration(minutes: 5)),
        createdAt: DateTime.now(),
      );
      fakeQuoteRepo.nextQuote = quote2;
      provider.setPickupLandmark(samaruLm2);
      provider.setDestinationLandmark(samaruLm1);
      await provider.requestFareQuote();

      fakeRideRepo.bookedRide = const RideModel(
        id: 'ride_2',
        status: 'REQUESTING',
        pickup: RideLandmarkPoint(name: 'North Gate', campus: 'SAMARU'),
        destination: RideLandmarkPoint(name: 'Senate', campus: 'SAMARU'),
        fareAmount: 400.0,
        fareCurrency: 'NGN',
        vehicleCategory: 'CAR',
      );
      await provider.bookRide();
      final key2 = fakeRideRepo.recordedIdempotencyKeys.last;

      // Keys must be completely distinct
      expect(key1, isNot(equals(key2)));
      expect(key1, startsWith('abu_idemp_'));
      expect(key2, startsWith('abu_idemp_'));
    });

    test(
        'Concurrent duplicate booking submissions are blocked by isBooking guard',
        () async {
      final quote = QuoteModel(
        id: 'q_concurrent_test',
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
        priceLockHash: 'hash_conc',
        isExpired: false,
        expiresAt: DateTime.now().add(const Duration(minutes: 5)),
        createdAt: DateTime.now(),
      );
      fakeQuoteRepo.nextQuote = quote;
      provider.setPickupLandmark(samaruLm1);
      provider.setDestinationLandmark(samaruLm2);
      await provider.requestFareQuote();

      fakeRideRepo.bookedRide = const RideModel(
        id: 'ride_conc_1',
        status: 'REQUESTING',
        pickup: RideLandmarkPoint(name: 'Senate', campus: 'SAMARU'),
        destination: RideLandmarkPoint(name: 'North Gate', campus: 'SAMARU'),
        fareAmount: 300.0,
        fareCurrency: 'NGN',
        vehicleCategory: 'TRICYCLE',
      );

      // Trigger two bookings concurrently
      final future1 = provider.bookRide();
      final future2 = provider.bookRide(); // Must be blocked immediately

      final results = await Future.wait([future1, future2]);

      // Exactly one succeeds, the other returned null immediately without reaching repo
      expect(results[0], isNotNull);
      expect(results[1], isNull);
      expect(fakeRideRepo.bookRideCallCount, 1);
    });

    group('Milestone 4.5 Passenger Experience Polish Tests', () {
      test(
          'swapLandmarks interchanges pickup and destination and triggers quote calculation',
          () async {
        final quote = QuoteModel(
          id: 'q_swap_test',
          pickup: const RideLandmarkPoint(name: 'North Gate', campus: 'SAMARU'),
          destination:
              const RideLandmarkPoint(name: 'Senate', campus: 'SAMARU'),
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
          priceLockHash: 'hash_swap',
          isExpired: false,
          expiresAt: DateTime.now().add(const Duration(minutes: 5)),
          createdAt: DateTime.now(),
        );
        fakeQuoteRepo.nextQuote = quote;

        provider.setPickupLandmark(samaruLm1);
        provider.setDestinationLandmark(samaruLm2);
        expect(provider.pickupLandmark?.id, 'lm_samaru_1');
        expect(provider.destinationLandmark?.id, 'lm_samaru_2');

        // Swap landmarks
        provider.swapLandmarks();
        expect(provider.pickupLandmark?.id, 'lm_samaru_2');
        expect(provider.destinationLandmark?.id, 'lm_samaru_1');

        await Future.delayed(Duration.zero);
        expect(provider.currentQuote?.id, 'q_swap_test');
      });

      test('clearPickupLandmark and clearDestinationLandmark clear state', () {
        provider.setPickupLandmark(samaruLm1);
        provider.setDestinationLandmark(samaruLm2);
        expect(provider.pickupLandmark, isNotNull);
        expect(provider.destinationLandmark, isNotNull);

        provider.clearPickupLandmark();
        expect(provider.pickupLandmark, isNull);
        expect(provider.destinationLandmark, isNotNull);
        expect(provider.currentQuote, isNull);

        provider.clearDestinationLandmark();
        expect(provider.destinationLandmark, isNull);
      });

      test(
          'bookRide preserves identical idempotency key on uncertain retry for same quote',
          () async {
        final quote = QuoteModel(
          id: 'q_idemp_retry_test',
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
          priceLockHash: 'hash_retry',
          isExpired: false,
          expiresAt: DateTime.now().add(const Duration(minutes: 5)),
          createdAt: DateTime.now(),
        );
        fakeQuoteRepo.nextQuote = quote;
        provider.setPickupLandmark(samaruLm1);
        provider.setDestinationLandmark(samaruLm2);
        await provider.requestFareQuote();

        // Simulate transient network failure on first book attempt
        fakeRideRepo.errorToThrow =
            const NetworkException(message: 'Connection timed out');
        final firstAttempt = await provider.bookRide();
        expect(firstAttempt, isNull);
        expect(provider.bookingError, contains('Connection timed out'));

        final firstKey = fakeRideRepo.recordedIdempotencyKeys.first;
        expect(provider.currentIdempotencyKey, firstKey);

        // Retry booking with same quote
        fakeRideRepo.bookedRide = const RideModel(
          id: 'ride_retry_success',
          status: 'REQUESTING',
          pickup: RideLandmarkPoint(name: 'Senate', campus: 'SAMARU'),
          destination: RideLandmarkPoint(name: 'North Gate', campus: 'SAMARU'),
          fareAmount: 300.0,
          fareCurrency: 'NGN',
          vehicleCategory: 'TRICYCLE',
        );
        final secondAttempt = await provider.bookRide();
        expect(secondAttempt, isNotNull);
        expect(fakeRideRepo.recordedIdempotencyKeys.length, 2);

        // The second attempt MUST use the EXACT same idempotency key as the first attempt
        final secondKey = fakeRideRepo.recordedIdempotencyKeys[1];
        expect(secondKey, equals(firstKey));
      });

      test('bookRide maps NO_DRIVERS_AVAILABLE to user-friendly message',
          () async {
        final quote = QuoteModel(
          id: 'q_no_drivers',
          pickup: const RideLandmarkPoint(name: 'Senate', campus: 'SAMARU'),
          destination:
              const RideLandmarkPoint(name: 'North Gate', campus: 'SAMARU'),
          vehicleCategory: 'CAR',
          distanceMeters: 2000,
          durationSeconds: 350,
          fareBreakdown: const FareBreakdownModel(
            baseFare: 200,
            distanceFare: 150,
            durationFare: 50,
            minimumFare: 300,
            rawTotal: 400,
            totalFare: 400,
          ),
          priceLockHash: 'hash_nd',
          isExpired: false,
          expiresAt: DateTime.now().add(const Duration(minutes: 5)),
          createdAt: DateTime.now(),
        );
        fakeQuoteRepo.nextQuote = quote;
        provider.setPickupLandmark(samaruLm1);
        provider.setDestinationLandmark(samaruLm2);
        await provider.requestFareQuote();

        fakeRideRepo.errorToThrow = const UnprocessableException(
          code: 'NO_DRIVERS_AVAILABLE',
          message: 'No active drivers matched the request criteria',
        );

        final result = await provider.bookRide();
        expect(result, isNull);
        expect(
          provider.bookingError,
          'No drivers are currently available for this route. Please try again shortly.',
        );
      });
    });
  });
}
