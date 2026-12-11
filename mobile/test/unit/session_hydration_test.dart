import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:abu_ride_mobile/core/config/app_config.dart';
import 'package:abu_ride_mobile/core/network/api_client.dart';
import 'package:abu_ride_mobile/features/auth/session_manager.dart';

import 'api_client_test.dart' show MockSecureStorageService, MockHttpClient;

void main() {
  group('Session Hydration & Role-Aware Navigation [Mocked API]', () {
    late MockSecureStorageService storage;
    const config = AppConfig(
      apiBaseUrl: 'http://localhost:5000/api/v1',
      socketBaseUrl: 'http://localhost:5000',
    );

    setUp(() {
      storage = MockSecureStorageService();
    });

    test('older ride refresh and network errors cannot overwrite newer state',
        () async {
      await storage.saveAuthToken('student-token');
      final older = Completer<http.Response>();
      final newer = Completer<http.Response>();
      var calls = 0;
      final client = MockHttpClient((request) async {
        if (request.url.path.endsWith('/auth/me')) {
          return http.Response(
              jsonEncode({
                'user': {
                  'id': 'user-1',
                  'full_name': 'Test Student',
                  'email': 'test@abu.edu.ng',
                  'phone': '+2348030000001',
                  'role': 'STUDENT',
                  'is_active': true,
                }
              }),
              200);
        }
        if (request.url.path.endsWith('/rides/active')) {
          calls++;
          if (calls == 1) return http.Response('{"active_ride":null}', 200);
          if (calls == 2) return older.future;
          if (calls == 3) return newer.future;
          return http.Response('{"error":{"message":"unavailable"}}', 503);
        }
        return http.Response('{}', 404);
      });
      final api = ApiClient(
          config: config, storageService: storage, httpClient: client);
      final session = SessionManager(apiClient: api, storageService: storage);
      await session.restoreSession();
      final first = session.refreshActiveRide();
      final second = session.refreshActiveRide();
      await Future<void>.delayed(Duration.zero);
      newer.complete(http.Response(
          jsonEncode({
            'active_ride': {'id': 'ride-1', 'status': 'DRIVER_ASSIGNED'}
          }),
          200));
      await second;
      older.complete(http.Response(
          jsonEncode({
            'active_ride': {'id': 'ride-1', 'status': 'REQUESTING'}
          }),
          200));
      await first;
      expect(session.activeRide?.status, 'DRIVER_ASSIGNED');
      await session.refreshActiveRide();
      expect(session.activeRide?.status, 'DRIVER_ASSIGNED');
      session.dispose();
    });

    test('Startup with no saved token transitions to unauthenticated status',
        () async {
      final mockHttp = MockHttpClient((request) async {
        return http.Response('{"error": "Should not be called"}', 500);
      });

      final apiClient = ApiClient(
          config: config, storageService: storage, httpClient: mockHttp);
      final sessionManager =
          SessionManager(apiClient: apiClient, storageService: storage);

      await sessionManager.restoreSession();

      expect(sessionManager.status, SessionStatus.unauthenticated);
      expect(sessionManager.isAuthenticated, isFalse);
      expect(sessionManager.currentUser, isNull);
    });

    test('Startup with student token hydrates user and sets passenger mode',
        () async {
      await storage.saveAuthToken('student_jwt_token_111');

      final mockHttp = MockHttpClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/auth/me')) {
          return http.Response(
            jsonEncode({
              'user': {
                'id': '660c1a2f1b8a9c0012a1b001',
                'full_name': 'Fatima Usman',
                'email': 'fatima@abu.edu.ng',
                'phone': '+2348031234567',
                'role': 'STUDENT',
                'matric_number': 'U22CS1010',
                'is_active': true,
              }
            }),
            200,
          );
        } else if (path.endsWith('/rides/active')) {
          return http.Response(jsonEncode({'active_ride': null}), 200);
        }
        return http.Response('{"error": "Not found"}', 404);
      });

      final apiClient = ApiClient(
          config: config, storageService: storage, httpClient: mockHttp);
      final sessionManager =
          SessionManager(apiClient: apiClient, storageService: storage);

      await sessionManager.restoreSession();

      expect(sessionManager.status, SessionStatus.authenticated);
      expect(sessionManager.isAuthenticated, isTrue);
      expect(sessionManager.currentUser?.fullName, 'Fatima Usman');
      expect(sessionManager.currentUser?.isStudent, isTrue);
      expect(sessionManager.isDriverRole, isFalse);
      expect(sessionManager.isApprovedDriver, isFalse);
      expect(sessionManager.activeMode, 'passenger');
      expect(sessionManager.activeRide, isNull);
    });

    test(
        'Startup with approved driver token hydrates profile and defaults to driver mode',
        () async {
      await storage.saveAuthToken('driver_jwt_token_222');

      final mockHttp = MockHttpClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/auth/me')) {
          return http.Response(
            jsonEncode({
              'user': {
                'id': '660c1a2f1b8a9c0012a1b099',
                'full_name': 'Garba Driver',
                'email': 'garba@abu.edu.ng',
                'phone': '+2348020000002',
                'role': 'DRIVER',
                'is_active': true,
              }
            }),
            200,
          );
        } else if (path.endsWith('/drivers/profile')) {
          return http.Response(
            jsonEncode({
              'driver_profile': {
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
              }
            }),
            200,
          );
        } else if (path.endsWith('/rides/active')) {
          return http.Response(jsonEncode({'active_ride': null}), 200);
        }
        return http.Response('{"error": "Not found"}', 404);
      });

      final apiClient = ApiClient(
          config: config, storageService: storage, httpClient: mockHttp);
      final sessionManager =
          SessionManager(apiClient: apiClient, storageService: storage);

      await sessionManager.restoreSession();

      expect(sessionManager.status, SessionStatus.authenticated);
      expect(sessionManager.currentUser?.isDriver, isTrue);
      expect(sessionManager.isApprovedDriver, isTrue);
      expect(sessionManager.activeMode, 'driver');
      expect(sessionManager.driverProfile?.vehicleDetails.plateNumber,
          'ABU-KNG-101');

      // Approved driver can toggle to passenger mode
      sessionManager.toggleAppMode();
      expect(sessionManager.activeMode, 'passenger');

      sessionManager.toggleAppMode();
      expect(sessionManager.activeMode, 'driver');
    });

    test(
        'Startup with pending driver profile remains unapproved and defaults to passenger mode',
        () async {
      await storage.saveAuthToken('pending_driver_token_333');

      final mockHttp = MockHttpClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/auth/me')) {
          return http.Response(
            jsonEncode({
              'user': {
                'id': '660c1a2f1b8a9c0012a1b077',
                'full_name': 'Pending Bala',
                'email': 'bala@abu.edu.ng',
                'phone': '+2348020000007',
                'role': 'DRIVER',
                'is_active': true,
              }
            }),
            200,
          );
        } else if (path.endsWith('/drivers/profile')) {
          return http.Response(
            jsonEncode({
              'driver_profile': {
                'driver_id': '660c1a2f1b8a9c0012a1b077',
                'approval_status': 'PENDING',
                'is_approved': false,
                'is_active': true,
                'is_suspended': false,
                'is_available': false,
                'vehicle_category': 'TRICYCLE',
                'vehicle_details': {'plate_number': 'N/A'},
                'authorized_campuses': ['SAMARU'],
              }
            }),
            200,
          );
        } else if (path.endsWith('/rides/active')) {
          return http.Response(jsonEncode({'active_ride': null}), 200);
        }
        return http.Response('{"error": "Not found"}', 404);
      });

      final apiClient = ApiClient(
          config: config, storageService: storage, httpClient: mockHttp);
      final sessionManager =
          SessionManager(apiClient: apiClient, storageService: storage);

      await sessionManager.restoreSession();

      expect(sessionManager.status, SessionStatus.authenticated);
      expect(sessionManager.isDriverRole, isTrue);
      expect(sessionManager.isApprovedDriver, isFalse);
      expect(sessionManager.activeMode, 'passenger');

      // Unapproved driver cannot toggle into driver mode
      sessionManager.toggleAppMode();
      expect(sessionManager.activeMode, 'passenger');
    });

    test('Startup recovers active ride from backend', () async {
      await storage.saveAuthToken('student_active_token_444');

      final mockHttp = MockHttpClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/auth/me')) {
          return http.Response(
            jsonEncode({
              'user': {
                'id': '660c1a2f1b8a9c0012a1b001',
                'full_name': 'Fatima Usman',
                'email': 'fatima@abu.edu.ng',
                'phone': '+2348031234567',
                'role': 'STUDENT',
                'is_active': true,
              }
            }),
            200,
          );
        } else if (path.endsWith('/rides/active')) {
          return http.Response(
            jsonEncode({
              'active_ride': {
                'id': 'ride_active_001',
                'status': 'DRIVER_ASSIGNED',
                'passenger_id': '660c1a2f1b8a9c0012a1b001',
                'pickup': {'name': 'North Gate', 'campus': 'SAMARU'},
                'destination': {'name': 'Senate', 'campus': 'SAMARU'},
                'fare': {'amount': 250.0, 'currency': 'NGN'},
                'vehicle_category': 'TRICYCLE',
              }
            }),
            200,
          );
        }
        return http.Response('{"error": "Not found"}', 404);
      });

      final apiClient = ApiClient(
          config: config, storageService: storage, httpClient: mockHttp);
      final sessionManager =
          SessionManager(apiClient: apiClient, storageService: storage);

      await sessionManager.restoreSession();

      expect(sessionManager.activeRide, isNotNull);
      expect(sessionManager.activeRide?.id, 'ride_active_001');
      expect(sessionManager.activeRide?.status, 'DRIVER_ASSIGNED');
    });

    test('Logout clears storage and resets session state to unauthenticated',
        () async {
      await storage.saveAuthToken('active_token_555');
      await storage.saveUserId('user_555');

      final mockHttp = MockHttpClient((request) async {
        return http.Response(
          jsonEncode({
            'user': {
              'id': 'user_555',
              'full_name': 'Aliyu Mohammed',
              'email': 'aliyu@abu.edu.ng',
              'phone': '+2348030000001',
              'role': 'STAFF',
              'is_active': true,
            }
          }),
          200,
        );
      });

      final apiClient = ApiClient(
          config: config, storageService: storage, httpClient: mockHttp);
      final sessionManager =
          SessionManager(apiClient: apiClient, storageService: storage);

      await sessionManager.restoreSession();
      expect(sessionManager.isAuthenticated, isTrue);

      await sessionManager.logout();

      expect(sessionManager.status, SessionStatus.unauthenticated);
      expect(sessionManager.isAuthenticated, isFalse);
      expect(sessionManager.currentUser, isNull);
      expect(sessionManager.driverProfile, isNull);
      expect(sessionManager.activeRide, isNull);
      expect(await storage.hasValidAuthToken(), isFalse);
    });
  });
}
