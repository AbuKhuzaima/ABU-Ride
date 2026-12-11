import 'package:flutter_test/flutter_test.dart';
import 'package:abu_ride_mobile/data/models/user_model.dart';
import 'package:abu_ride_mobile/data/models/auth_response_model.dart';
import 'package:abu_ride_mobile/data/models/driver_profile_model.dart';
import 'package:abu_ride_mobile/data/models/active_ride_model.dart';
import 'package:abu_ride_mobile/data/models/health_model.dart';

void main() {
  group('ABU Ride DTO & Models Parsing [Mocked JSON Fixtures]', () {
    test('UserModel parses complete student profile correctly', () {
      final json = {
        'id': '660c1a2f1b8a9c0012a1b001',
        'full_name': 'Fatima Usman',
        'email': 'fatima.usman@abu.edu.ng',
        'phone': '+2348031234567',
        'role': 'STUDENT',
        'matric_number': 'U22CS1010',
        'staff_number': null,
        'campus_residence': 'Amina Hall',
        'is_active': true,
        'created_at': '2026-10-28T14:00:00+00:00',
      };

      final user = UserModel.fromJson(json);

      expect(user.id, '660c1a2f1b8a9c0012a1b001');
      expect(user.fullName, 'Fatima Usman');
      expect(user.email, 'fatima.usman@abu.edu.ng');
      expect(user.phone, '+2348031234567');
      expect(user.role, 'STUDENT');
      expect(user.isStudent, isTrue);
      expect(user.isDriver, isFalse);
      expect(user.matricNumber, 'U22CS1010');
      expect(user.staffNumber, isNull);
      expect(user.campusResidence, 'Amina Hall');
      expect(user.isActive, isTrue);
      expect(user.createdAt, isNotNull);
    });

    test('UserModel handles missing and null optional fields safely', () {
      final json = {
        'id': '660c1a2f1b8a9c0012a1b002',
        'full_name': 'Ibrahim Musa',
        'email': 'ibrahim@abu.edu.ng',
        'phone': '+2348021112233',
        'role': 'STAFF',
      };

      final user = UserModel.fromJson(json);

      expect(user.isStaff, isTrue);
      expect(user.matricNumber, isNull);
      expect(user.staffNumber, isNull);
      expect(user.campusResidence, isNull);
      expect(user.isActive, isTrue); // default
      expect(user.createdAt, isNull);
    });

    test(
        'AuthResponseModel parses authentication tokens and nested user object',
        () {
      final json = {
        'message': 'Authentication successful.',
        'access_token': 'mock_jwt_token_header.payload.signature',
        'token_type': 'Bearer',
        'expires_in_minutes': 1440,
        'user': {
          'id': '660c1a2f1b8a9c0012a1b099',
          'full_name': 'Garba Driver',
          'email': 'garba.driver@abu.edu.ng',
          'phone': '+2348020000002',
          'role': 'DRIVER',
          'is_active': true,
        },
      };

      final auth = AuthResponseModel.fromJson(json);

      expect(auth.accessToken, 'mock_jwt_token_header.payload.signature');
      expect(auth.tokenType, 'Bearer');
      expect(auth.expiresInMinutes, 1440);
      expect(auth.user.fullName, 'Garba Driver');
      expect(auth.user.isDriver, isTrue);
    });

    test('DriverProfileModel parses operational status and vehicle details',
        () {
      final json = {
        'driver_id': '660c1a2f1b8a9c0012a1b099',
        'approval_status': 'APPROVED',
        'is_approved': true,
        'is_active': true,
        'is_suspended': false,
        'is_available': true,
        'vehicle_category': 'TRICYCLE',
        'vehicle_details': {
          'plate_number': 'ABU-KNG-101',
          'make': 'Bajaj',
          'model': 'RE Compact',
          'color': 'Yellow/Green',
        },
        'authorized_campuses': ['SAMARU', 'KONGO'],
        'active_ride_id': null,
      };

      final profile = DriverProfileModel.fromJson(json);

      expect(profile.driverId, '660c1a2f1b8a9c0012a1b099');
      expect(profile.approvalStatus, 'APPROVED');
      expect(profile.isApproved, isTrue);
      expect(profile.isOperational, isTrue);
      expect(profile.isAvailable, isTrue);
      expect(profile.vehicleDetails.plateNumber, 'ABU-KNG-101');
      expect(profile.vehicleDetails.displayName,
          'Yellow/Green Bajaj RE Compact (ABU-KNG-101)');
      expect(profile.authorizedCampuses, contains('SAMARU'));
      expect(profile.authorizedCampuses, contains('KONGO'));
      expect(profile.activeRideId, isNull);
    });

    test('ActiveRideResponseModel parses active ride and idle null responses',
        () {
      // Idle response: {"active_ride": null}
      final idleJson = {'active_ride': null};
      final idleResp = ActiveRideResponseModel.fromJson(idleJson);
      expect(idleResp.hasActiveRide, isFalse);
      expect(idleResp.activeRide, isNull);

      // Active trip response
      final activeJson = {
        'active_ride': {
          'id': '671fd6251410f8fa8bc3201f',
          'status': 'TRIP_IN_PROGRESS',
          'passenger_id': '660c1a2f1b8a9c0012a1b001',
          'driver_id': '660c1a2f1b8a9c0012a1b099',
          'pickup': {
            'name': 'Samaru North Gate',
            'campus': 'SAMARU',
            'latitude': 11.15785,
            'longitude': 7.64812,
          },
          'destination': {
            'name': 'Senate Building',
            'campus': 'SAMARU',
            'latitude': 11.15234,
            'longitude': 7.65123,
          },
          'fare': {
            'amount': 300.0,
            'currency': 'NGN',
          },
          'vehicle_category': 'TRICYCLE',
          'driver_info': {
            'name': 'Garba Driver',
            'phone': '+2348020000002',
          },
          'created_at': '2026-10-28T14:10:00+00:00',
        }
      };

      final activeResp = ActiveRideResponseModel.fromJson(activeJson);
      expect(activeResp.hasActiveRide, isTrue);
      expect(activeResp.activeRide!.id, '671fd6251410f8fa8bc3201f');
      expect(activeResp.activeRide!.status, 'TRIP_IN_PROGRESS');
      expect(activeResp.activeRide!.isInProgress, isTrue);
      expect(activeResp.activeRide!.pickup.name, 'Samaru North Gate');
      expect(activeResp.activeRide!.destination.name, 'Senate Building');
      expect(activeResp.activeRide!.fareAmount, 300.0);
      expect(activeResp.activeRide!.driverName, 'Garba Driver');
    });

    test(
        '[REGRESSION Task A] RideModel parses backend total_fare and GeoJSON coordinates',
        () {
      final backendJson = {
        'id': '6720f1a23456789012345678',
        'ride_code': 'ABU-RIDE-20261030-345678',
        'status': 'REQUESTING',
        'passenger_id': '660c1a2f1b8a9c0012a1b001',
        'pickup': {
          'id': '660c1a2f1b8a9c0012a1b101',
          'code': 'SENATE',
          'name': 'Senate Building',
          'campus': 'SAMARU',
          'coordinates': [7.6534, 11.1523], // [longitude, latitude]
        },
        'destination': {
          'id': '660c1a2f1b8a9c0012a1b102',
          'code': 'NORTH_GATE',
          'name': 'North Gate',
          'campus': 'SAMARU',
          'location': {
            'type': 'Point',
            'coordinates': [7.6481, 11.1578],
          },
        },
        'fare': {
          'base_fare': 200.0,
          'distance_fare': 150.0,
          'duration_fare': 50.0,
          'minimum_fare': 300.0,
          'raw_total': 400.0,
          'total_fare': 400.0,
          'currency': 'NGN',
        },
        'vehicle_category': 'CAR',
        'distance_meters': 1500,
        'duration_seconds': 300,
        'created_at': '2026-10-30T07:00:00+00:00',
      };

      final ride = RideModel.fromJson(backendJson);

      // Verify total_fare prioritization
      expect(ride.fareAmount, 400.0);
      expect(ride.fareCurrency, 'NGN');

      // Verify GeoJSON coordinates parsing [longitude, latitude]
      expect(ride.pickup.longitude, 7.6534);
      expect(ride.pickup.latitude, 11.1523);
      expect(ride.destination.longitude, 7.6481);
      expect(ride.destination.latitude, 11.1578);

      // Verify ride code and metrics
      expect(ride.rideCode, 'ABU-RIDE-20261030-345678');
      expect(ride.distanceMeters, 1500);
      expect(ride.durationSeconds, 300);
      expect(ride.isRequesting, isTrue);
    });

    test(
        '[REGRESSION Task A] RideLandmarkPoint handles malformed or missing coordinates safely',
        () {
      // Empty coordinates
      final emptyCoords = RideLandmarkPoint.fromJson({
        'name': 'Test Landmark',
        'campus': 'KONGO',
        'coordinates': [],
      });
      expect(emptyCoords.latitude, isNull);
      expect(emptyCoords.longitude, isNull);

      // Malformed non-numeric coordinates
      final malformed = RideLandmarkPoint.fromJson({
        'name': 'Malformed Landmark',
        'campus': 'SAMARU',
        'coordinates': ['invalid', 'coords'],
      });
      expect(malformed.latitude, isNull);
      expect(malformed.longitude, isNull);
    });

    test('HealthModel parses health response correctly', () {
      final json = {
        'service': 'ABU Ride API',
        'status': 'healthy',
        'version': '0.2.0-milestone2',
        'timestamp': '2026-10-28T14:59:04.490944+00:00',
        'components': {
          'api': {'status': 'up'},
          'database': {'status': 'connected', 'database': 'abu_ride'}
        }
      };

      final health = HealthModel.fromJson(json);

      expect(health.service, 'ABU Ride API');
      expect(health.status, 'healthy');
      expect(health.isDatabaseConnected, isTrue);
      expect(health.isHealthy, isTrue);
    });
  });
}
