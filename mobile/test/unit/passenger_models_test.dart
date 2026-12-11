import 'package:flutter_test/flutter_test.dart';
import 'package:abu_ride_mobile/data/models/landmark_model.dart';
import 'package:abu_ride_mobile/data/models/quote_model.dart';

void main() {
  group('Passenger DTOs & Models Parsing [Mocked JSON Fixtures]', () {
    test(
        'LandmarkModel parses complete landmark document with GeoJSON location',
        () {
      final json = {
        'id': '660c1a2f1b8a9c0012a1b101',
        'code': 'LND_SAMARU_SENATE',
        'name': 'Senate Building',
        'campus': 'SAMARU',
        'location': {
          'type': 'Point',
          'coordinates': [7.65345, 11.15234], // [lng, lat]
        },
        'category': 'ADMINISTRATIVE',
        'description': 'Main university administrative complex.',
        'is_active': true,
        'is_development_placeholder': false,
      };

      final landmark = LandmarkModel.fromJson(json);

      expect(landmark.id, '660c1a2f1b8a9c0012a1b101');
      expect(landmark.code, 'LND_SAMARU_SENATE');
      expect(landmark.name, 'Senate Building');
      expect(landmark.campus, 'SAMARU');
      expect(landmark.isSamaru, isTrue);
      expect(landmark.isKongo, isFalse);
      expect(landmark.longitude, 7.65345);
      expect(landmark.latitude, 11.15234);
      expect(landmark.category, 'ADMINISTRATIVE');
      expect(landmark.description, contains('Main university'));
      expect(landmark.isActive, isTrue);
    });

    test('LandmarkListResponse parses collection and count correctly', () {
      final json = {
        'count': 2,
        'landmarks': [
          {
            'id': '660c1a2f1b8a9c0012a1b101',
            'code': 'SENATE',
            'name': 'Senate Building',
            'campus': 'SAMARU',
            'location': {
              'type': 'Point',
              'coordinates': [7.65, 11.15],
            },
            'is_active': true,
          },
          {
            'id': '660c1a2f1b8a9c0012a1b102',
            'code': 'KONGO_LAW',
            'name': 'Faculty of Law',
            'campus': 'KONGO',
            'location': {
              'type': 'Point',
              'coordinates': [7.72, 11.08],
            },
            'is_active': true,
          },
        ]
      };

      final response = LandmarkListResponse.fromJson(json);

      expect(response.count, 2);
      expect(response.landmarks.length, 2);
      expect(response.landmarks[0].name, 'Senate Building');
      expect(response.landmarks[1].name, 'Faculty of Law');
      expect(response.landmarks[1].isKongo, isTrue);
    });

    test(
        'FareBreakdownModel parses all price components and total_fare correctly',
        () {
      final json = {
        'base_fare': 150.0,
        'distance_fare': 120.0,
        'duration_fare': 45.0,
        'raw_total': 315.0,
        'minimum_fare': 250.0,
        'total_fare': 315.0,
        'currency': 'NGN',
      };

      final breakdown = FareBreakdownModel.fromJson(json);

      expect(breakdown.baseFare, 150.0);
      expect(breakdown.distanceFare, 120.0);
      expect(breakdown.durationFare, 45.0);
      expect(breakdown.rawTotal, 315.0);
      expect(breakdown.minimumFare, 250.0);
      expect(breakdown.totalFare, 315.0);
      expect(breakdown.currency, 'NGN');
    });

    test(
        'QuoteModel parses full quote response with price-lock hash and countdown',
        () {
      final expiryTime =
          DateTime.now().add(const Duration(minutes: 4, seconds: 50));
      final json = {
        'id': '6720f1a23456789012345999',
        'user_id': '660c1a2f1b8a9c0012a1b001',
        'pickup': {
          'id': '660c1a2f1b8a9c0012a1b101',
          'code': 'SENATE',
          'name': 'Senate Building',
          'campus': 'SAMARU',
          'coordinates': [7.6534, 11.1523],
        },
        'destination': {
          'id': '660c1a2f1b8a9c0012a1b102',
          'code': 'NORTH_GATE',
          'name': 'North Gate',
          'campus': 'SAMARU',
          'coordinates': [7.6481, 11.1578],
        },
        'vehicle_category': 'TRICYCLE',
        'distance_meters': 2400,
        'duration_seconds': 360,
        'fare_breakdown': {
          'base_fare': 100.0,
          'distance_fare': 180.0,
          'duration_fare': 60.0,
          'minimum_fare': 200.0,
          'raw_total': 340.0,
          'total_fare': 340.0,
          'currency': 'NGN',
        },
        'price_lock_hash':
            'a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90',
        'is_expired': false,
        'expires_at': expiryTime.toIso8601String(),
        'created_at': DateTime.now().toIso8601String(),
      };

      final quote = QuoteModel.fromJson(json);

      expect(quote.id, '6720f1a23456789012345999');
      expect(quote.userId, '660c1a2f1b8a9c0012a1b001');
      expect(quote.pickup.name, 'Senate Building');
      expect(quote.destination.name, 'North Gate');
      expect(quote.vehicleCategory, 'TRICYCLE');
      expect(quote.distanceMeters, 2400);
      expect(quote.durationSeconds, 360);
      expect(quote.formattedDistance, '2.4 km');
      expect(quote.formattedDuration, '6 mins');
      expect(quote.totalFare, 340.0);
      expect(quote.hasExpired, isFalse);
      expect(quote.remainingSeconds, greaterThan(250));
      expect(quote.priceLockHash, startsWith('a1b2c3d4'));
    });

    test('QuoteResponseModel parses guest quote with guest_booking_token', () {
      final json = {
        'message': 'Fare quote generated successfully.',
        'quote': {
          'id': '6720f1a23456789012345888',
          'user_id': null,
          'pickup': {'name': 'Ribadu Hall', 'campus': 'SAMARU'},
          'destination': {'name': 'Main Gate', 'campus': 'SAMARU'},
          'vehicle_category': 'CAR',
          'distance_meters': 800,
          'duration_seconds': 120,
          'fare_breakdown': {
            'total_fare': 450.0,
            'currency': 'NGN',
          },
          'price_lock_hash': 'abcdef123456',
          'is_expired': false,
          'expires_at':
              DateTime.now().add(const Duration(minutes: 5)).toIso8601String(),
          'created_at': DateTime.now().toIso8601String(),
        },
        'guest_booking_token': 'mock_guest_jwt_token_payload',
      };

      final response = QuoteResponseModel.fromJson(json);

      expect(response.message, 'Fare quote generated successfully.');
      expect(response.guestBookingToken, 'mock_guest_jwt_token_payload');
      expect(response.quote.totalFare, 450.0);
      expect(response.quote.guestBookingToken, 'mock_guest_jwt_token_payload');
      expect(response.quote.formattedDistance, '800 m');
      expect(response.quote.formattedDuration, '2 mins');
    });
  });
}
