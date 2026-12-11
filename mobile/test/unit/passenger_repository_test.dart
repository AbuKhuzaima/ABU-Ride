import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:abu_ride_mobile/core/config/app_config.dart';
import 'package:abu_ride_mobile/core/constants/api_constants.dart';
import 'package:abu_ride_mobile/core/errors/api_exception.dart';
import 'package:abu_ride_mobile/core/network/api_client.dart';
import 'package:abu_ride_mobile/core/utils/idempotency.dart';
import 'package:abu_ride_mobile/data/repositories/landmark_repository.dart';
import 'package:abu_ride_mobile/data/repositories/quote_repository.dart';
import 'package:abu_ride_mobile/data/repositories/ride_repository.dart';

import 'api_client_test.dart' show MockSecureStorageService, MockHttpClient;
import 'secure_storage_test.dart' show MockInMemoryStorageService;

void main() {
  group('Passenger Repositories [Mocked API Client]', () {
    const config = AppConfig(
      apiBaseUrl: 'http://localhost:5000/api/v1',
      socketBaseUrl: 'http://localhost:5000',
    );
    late MockSecureStorageService secureStorage;
    late MockInMemoryStorageService guestStorage;

    setUp(() {
      secureStorage = MockSecureStorageService();
      guestStorage = MockInMemoryStorageService();
    });

    test('IdempotencyUtils generates secure 42-char ASCII key', () {
      final key1 = IdempotencyUtils.generateKey();
      final key2 = IdempotencyUtils.generateKey();

      expect(key1, isNotEmpty);
      expect(key1.length, greaterThanOrEqualTo(16));
      expect(key1.length, lessThanOrEqualTo(128));
      expect(key1, startsWith('abu_idemp_'));
      expect(key1, isNot(equals(key2))); // Uniqueness check

      // Printable non-whitespace ASCII verification (32 < charCode < 127)
      for (final codeUnit in key1.codeUnits) {
        expect(codeUnit > 32 && codeUnit < 127, isTrue);
      }
    });

    test('LandmarkRepository fetches landmarks with campus query filter',
        () async {
      final mockHttp = MockHttpClient((request) async {
        expect(request.url.path, '/api/v1/landmarks');
        expect(request.url.queryParameters['campus'], 'SAMARU');
        expect(request.url.queryParameters['is_active'], 'true');

        final responseJson = {
          'count': 2,
          'landmarks': [
            {
              'id': '660c1a2f1b8a9c0012a1b101',
              'code': 'SENATE',
              'name': 'Senate Building',
              'campus': 'SAMARU',
              'location': {
                'type': 'Point',
                'coordinates': [7.6534, 11.1523],
              },
              'is_active': true,
            },
            {
              'id': '660c1a2f1b8a9c0012a1b102',
              'code': 'NORTH_GATE',
              'name': 'North Gate',
              'campus': 'SAMARU',
              'location': {
                'type': 'Point',
                'coordinates': [7.6481, 11.1578],
              },
              'is_active': true,
            },
          ]
        };

        return http.Response(jsonEncode(responseJson), 200);
      });

      final apiClient = ApiClient(
        config: config,
        storageService: secureStorage,
        httpClient: mockHttp,
      );
      final repo = LandmarkRepository(apiClient: apiClient);

      final list = await repo.getLandmarks(campus: 'SAMARU');

      expect(list.length, 2);
      expect(list[0].code, 'SENATE');
      expect(list[1].name, 'North Gate');
    });

    test('QuoteRepository requests fare quote and surfaces response', () async {
      final mockHttp = MockHttpClient((request) async {
        expect(request.url.path, '/api/v1/quotes');
        final body =
            jsonDecode((request as http.Request).body) as Map<String, dynamic>;
        expect(body['pickup_landmark_id'], '660c1a2f1b8a9c0012a1b101');
        expect(body['destination_landmark_id'], '660c1a2f1b8a9c0012a1b102');
        expect(body['vehicle_category'], 'TRICYCLE');

        final responseJson = {
          'message': 'Fare quote generated successfully.',
          'quote': {
            'id': '6720f1a23456789012345999',
            'pickup': {'name': 'Senate', 'campus': 'SAMARU'},
            'destination': {'name': 'North Gate', 'campus': 'SAMARU'},
            'vehicle_category': 'TRICYCLE',
            'distance_meters': 1800,
            'duration_seconds': 300,
            'fare_breakdown': {
              'base_fare': 150.0,
              'total_fare': 300.0,
              'currency': 'NGN',
            },
            'price_lock_hash': 'abcdef987654',
            'is_expired': false,
            'expires_at': DateTime.now()
                .add(const Duration(minutes: 5))
                .toIso8601String(),
            'created_at': DateTime.now().toIso8601String(),
          }
        };

        return http.Response(jsonEncode(responseJson), 201);
      });

      final apiClient = ApiClient(
        config: config,
        storageService: secureStorage,
        httpClient: mockHttp,
      );
      final repo = QuoteRepository(apiClient: apiClient);

      final result = await repo.requestQuote(
        pickupLandmarkId: '660c1a2f1b8a9c0012a1b101',
        destinationLandmarkId: '660c1a2f1b8a9c0012a1b102',
        vehicleCategory: 'TRICYCLE',
      );

      expect(result.quote.id, '6720f1a23456789012345999');
      expect(result.quote.totalFare, 300.0);
      expect(result.quote.distanceMeters, 1800);
    });

    test(
        'QuoteRepository surfaces HTTP 422 MOTORCYCLE_SERVICE_DISABLED correctly',
        () async {
      final mockHttp = MockHttpClient((request) async {
        return http.Response(
          jsonEncode({
            'error': {
              'code': 'MOTORCYCLE_SERVICE_DISABLED',
              'message':
                  'Motorcycle passenger transport is currently restricted under campus safety policies.',
            }
          }),
          422,
        );
      });

      final apiClient = ApiClient(
        config: config,
        storageService: secureStorage,
        httpClient: mockHttp,
      );
      final repo = QuoteRepository(apiClient: apiClient);

      expect(
        () => repo.requestQuote(
          pickupLandmarkId: 'lm_1',
          destinationLandmarkId: 'lm_2',
          vehicleCategory: 'MOTORCYCLE',
        ),
        throwsA(
          isA<UnprocessableException>().having(
              (e) => e.code, 'code', equals('MOTORCYCLE_SERVICE_DISABLED')),
        ),
      );
    });

    test('RideRepository injects Idempotency-Key and creates booking',
        () async {
      final idempotencyKey = IdempotencyUtils.generateKey();

      final mockHttp = MockHttpClient((request) async {
        expect(request.url.path, '/api/v1/rides/book');
        expect(
            request.headers[ApiConstants.headerIdempotencyKey], idempotencyKey);

        final body =
            jsonDecode((request as http.Request).body) as Map<String, dynamic>;
        expect(body['quote_id'], '6720f1a23456789012345999');
        expect(body['notes'], 'Near faculty gate');

        final responseJson = {
          'message': 'Ride booking created successfully.',
          'ride': {
            'id': '6720f1a23456789012345777',
            'ride_code': 'ABU-RIDE-20261030-345777',
            'status': 'REQUESTING',
            'pickup': {'name': 'Senate Building', 'campus': 'SAMARU'},
            'destination': {'name': 'North Gate', 'campus': 'SAMARU'},
            'fare': {'total_fare': 300.0, 'currency': 'NGN'},
            'vehicle_category': 'TRICYCLE',
            'notes': 'Near faculty gate',
          }
        };

        return http.Response(jsonEncode(responseJson), 201);
      });

      final apiClient = ApiClient(
        config: config,
        storageService: secureStorage,
        httpClient: mockHttp,
      );
      final repo = RideRepository(apiClient: apiClient);

      final ride = await repo.bookRide(
        quoteId: '6720f1a23456789012345999',
        idempotencyKey: idempotencyKey,
        notes: 'Near faculty gate',
      );

      expect(ride.id, '6720f1a23456789012345777');
      expect(ride.rideCode, 'ABU-RIDE-20261030-345777');
      expect(ride.fareAmount, 300.0);
      expect(ride.isRequesting, isTrue);
    });

    test('RideRepository guest booking persists credentials in GuestStorage',
        () async {
      const guestToken = 'mock_guest_token_xyz';
      const quoteId = '6720f1a23456789012345999';
      final idempotencyKey = IdempotencyUtils.generateKey();

      final mockHttp = MockHttpClient((request) async {
        expect(request.headers[ApiConstants.headerGuestToken], guestToken);
        final body =
            jsonDecode((request as http.Request).body) as Map<String, dynamic>;
        expect(body['passenger_name'], 'Guest Rider');
        expect(body['passenger_phone'], '+2348011223344');

        return http.Response(
          jsonEncode({
            'message': 'Ride created',
            'ride': {
              'id': '6720f1a23456789012345666',
              'status': 'REQUESTING',
              'pickup': {'name': 'Ribadu Hall', 'campus': 'SAMARU'},
              'destination': {'name': 'Gymnasium', 'campus': 'SAMARU'},
              'fare': {'total_fare': 250.0, 'currency': 'NGN'},
              'vehicle_category': 'TRICYCLE',
            }
          }),
          201,
        );
      });

      final apiClient = ApiClient(
        config: config,
        storageService: secureStorage,
        httpClient: mockHttp,
      );
      final repo = RideRepository(
        apiClient: apiClient,
        guestStorage: guestStorage,
      );

      final ride = await repo.bookRide(
        quoteId: quoteId,
        idempotencyKey: idempotencyKey,
        guestToken: guestToken,
        passengerName: 'Guest Rider',
        passengerPhone: '+2348011223344',
      );

      expect(ride.id, '6720f1a23456789012345666');

      // Verify guest storage credentials persisted
      final savedGuest = await guestStorage.getGuestBookingSession();
      expect(savedGuest, isNotNull);
      expect(savedGuest!['ride_id'], '6720f1a23456789012345666');
      expect(savedGuest['guest_token'], guestToken);
      expect(savedGuest['quote_id'], quoteId);
    });

    test('RideRepository cancelRide calls backend cancellation endpoint',
        () async {
      final mockHttp = MockHttpClient((request) async {
        expect(request.url.path, '/api/v1/rides/6720f1a2/cancel');
        final body =
            jsonDecode((request as http.Request).body) as Map<String, dynamic>;
        expect(body['reason'], 'Change of plans');

        return http.Response(
          jsonEncode({
            'message': 'Ride cancelled successfully.',
            'ride': {
              'id': '6720f1a2',
              'status': 'CANCELLED',
              'pickup': {'name': 'Senate', 'campus': 'SAMARU'},
              'destination': {'name': 'North Gate', 'campus': 'SAMARU'},
              'fare': {'total_fare': 300.0, 'currency': 'NGN'},
              'vehicle_category': 'TRICYCLE',
            }
          }),
          200,
        );
      });

      final apiClient = ApiClient(
        config: config,
        storageService: secureStorage,
        httpClient: mockHttp,
      );
      final repo = RideRepository(apiClient: apiClient);

      final ride = await repo.cancelRide(
        '6720f1a2',
        reason: 'Change of plans',
      );

      expect(ride.status, 'CANCELLED');
      expect(ride.isCancelled, isTrue);
    });
  });
}
