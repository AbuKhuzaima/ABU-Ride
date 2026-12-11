import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:abu_ride_mobile/core/config/app_config.dart';
import 'package:abu_ride_mobile/core/errors/api_exception.dart';
import 'package:abu_ride_mobile/core/network/api_client.dart';
import 'package:abu_ride_mobile/data/repositories/driver_repository.dart';
import 'package:abu_ride_mobile/features/auth/session_manager.dart';
import 'package:abu_ride_mobile/features/driver/driver_provider.dart';

import '../unit/api_client_test.dart' show MockSecureStorageService;
import '../unit/driver_provider_test.dart' show FakeLocationService;

void main() {
  const backendBaseUrl = 'http://127.0.0.1:5000/api/v1';
  const socketBaseUrl = 'http://127.0.0.1:5000';

  group('ABU Ride Driver Live E2E Integration Suite (Local Controlled Backend)',
      () {
    late http.Client realHttpClient;
    late MockSecureStorageService secureStorage;
    late ApiClient apiClient;
    late DriverRepository driverRepo;
    late SessionManager sessionManager;
    late DriverProvider driverProvider;

    setUp(() {
      realHttpClient = http.Client();
      secureStorage = MockSecureStorageService();

      const config = AppConfig(
        apiBaseUrl: backendBaseUrl,
        socketBaseUrl: socketBaseUrl,
      );

      apiClient = ApiClient(
        config: config,
        storageService: secureStorage,
        httpClient: realHttpClient,
      );

      driverRepo = DriverRepository(apiClient: apiClient);

      sessionManager = SessionManager(
        apiClient: apiClient,
        storageService: secureStorage,
      );

      driverProvider = DriverProvider(
        driverRepository: driverRepo,
        sessionManager: sessionManager,
        locationService: FakeLocationService(),
      );
    });

    tearDown(() {
      realHttpClient.close();
      driverProvider.dispose();
      sessionManager.dispose();
    });

    test('1. Backend health check for driver test suite', () async {
      final res = await realHttpClient.get(Uri.parse('$backendBaseUrl/health'));
      expect(res.statusCode, 200);
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      expect(json['status'], 'healthy');
    });

    test(
        '2. Approved driver authenticates, hydrates profile and enters driver mode',
        () async {
      await sessionManager.login(
        identifier: 'garba.driver@abu.edu.ng',
        password: 'DriverPass123!',
      );

      expect(sessionManager.isAuthenticated, isTrue);
      expect(sessionManager.currentUser?.role, 'DRIVER');
      expect(sessionManager.isApprovedDriver, isTrue);
      expect(sessionManager.activeMode, 'driver');
      expect(sessionManager.driverProfile, isNotNull);
      expect(sessionManager.driverProfile?.approvalStatus, 'APPROVED');
      expect(sessionManager.driverProfile?.vehicleCategory, 'TRICYCLE');
      expect(
          sessionManager.driverProfile?.authorizedCampuses, contains('SAMARU'));
    });

    test('3. Shift availability toggles offline and online via live backend',
        () async {
      await sessionManager.login(
        identifier: 'garba.driver@abu.edu.ng',
        password: 'DriverPass123!',
      );

      // Toggle offline
      final offlineSuccess = await driverProvider.toggleAvailability(false);
      expect(offlineSuccess, isTrue);
      expect(driverProvider.isOnline, isFalse);

      // Toggle online
      final onlineSuccess = await driverProvider.toggleAvailability(true);
      expect(onlineSuccess, isTrue);
      expect(driverProvider.isOnline, isTrue);
    });

    test('4. Live dispatch offers queue query succeeds for online driver',
        () async {
      await sessionManager.login(
        identifier: 'garba.driver@abu.edu.ng',
        password: 'DriverPass123!',
      );

      await driverProvider.loadAvailableOffers();
      expect(driverProvider.offersError, isNull);
      expect(driverProvider.availableOffers, isA<List>());
    });

    test(
        '5. Non-driver student role is forbidden from accessing driver profile',
        () async {
      await sessionManager.login(
        identifier: 'aliyu@abu.edu.ng',
        password: 'SecurePass123!',
      );

      expect(sessionManager.currentUser?.role, 'STUDENT');
      expect(sessionManager.isApprovedDriver, isFalse);

      // Attempting to call driver profile endpoint should be rejected with 403 Forbidden
      expect(
        () => driverRepo.getDriverProfile(),
        throwsA(isA<ForbiddenException>()),
      );
    });

    test(
        '6. Mode switching is allowed when driver has no active in-progress trip',
        () async {
      await sessionManager.login(
        identifier: 'garba.driver@abu.edu.ng',
        password: 'DriverPass123!',
      );

      expect(sessionManager.activeMode, 'driver');

      final switchedToPassenger = sessionManager.toggleAppMode();
      expect(switchedToPassenger, isTrue);
      expect(sessionManager.activeMode, 'passenger');

      final switchedBackToDriver = sessionManager.toggleAppMode();
      expect(switchedBackToDriver, isTrue);
      expect(sessionManager.activeMode, 'driver');
    });
  });
}
