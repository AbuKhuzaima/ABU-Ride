import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:abu_ride_mobile/core/config/app_config.dart';
import 'package:abu_ride_mobile/core/network/api_client.dart';
import 'package:abu_ride_mobile/core/storage/guest_storage_service.dart';
import 'package:abu_ride_mobile/core/storage/secure_storage_service.dart';
import 'package:abu_ride_mobile/data/models/active_ride_model.dart';
import 'package:abu_ride_mobile/data/models/driver_profile_model.dart';
import 'package:abu_ride_mobile/data/models/landmark_model.dart';
import 'package:abu_ride_mobile/data/models/user_model.dart';
import 'package:abu_ride_mobile/features/auth/session_manager.dart';
import 'package:abu_ride_mobile/features/passenger/passenger_booking_provider.dart';
import 'package:abu_ride_mobile/features/passenger/presentation/passenger_home_screen.dart';

import '../unit/api_client_test.dart' show MockSecureStorageService;
import '../unit/passenger_provider_test.dart'
    show FakeLandmarkRepository, FakeQuoteRepository, FakeRideRepository;
import '../unit/secure_storage_test.dart' show MockInMemoryStorageService;

class FakeSessionManager extends ChangeNotifier implements SessionManager {
  UserModel? _user;
  RideModel? _activeRide;
  bool _isApprovedDriver = false;

  @override
  UserModel? get currentUser => _user;
  @override
  RideModel? get activeRide => _activeRide;
  @override
  bool get isApprovedDriver => _isApprovedDriver;
  @override
  DriverProfileModel? get driverProfile => null;
  @override
  bool get isAuthenticated => true;
  @override
  bool get isDriverRole => false;
  @override
  bool get isInDriverMode => false;
  @override
  String get activeMode => 'passenger';
  @override
  String? get errorMessage => null;
  @override
  SessionStatus get status => SessionStatus.authenticated;

  void setUser(UserModel user) {
    _user = user;
    notifyListeners();
  }

  void setActiveRide(RideModel? ride) {
    _activeRide = ride;
    notifyListeners();
  }

  void setApprovedDriver(bool val) {
    _isApprovedDriver = val;
    notifyListeners();
  }

  @override
  Future<void> refreshActiveRide() async {}

  @override
  bool toggleAppMode() => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('PassengerHomeScreen Widget Tests', () {
    late FakeSessionManager sessionManager;
    late FakeLandmarkRepository fakeLandmarkRepo;
    late FakeQuoteRepository fakeQuoteRepo;
    late FakeRideRepository fakeRideRepo;
    late PassengerBookingProvider bookingProvider;

    const studentUser = UserModel(
      id: 'usr_1',
      fullName: 'Amina Bello',
      email: 'amina.bello@abu.edu.ng',
      phone: '+2348012345678',
      role: 'STUDENT',
      matricNumber: 'U22CS1020',
      isActive: true,
    );

    const landmarkSenate = LandmarkModel(
      id: 'lm_senate',
      code: 'SENATE',
      name: 'Senate Building',
      campus: 'SAMARU',
      longitude: 7.6534,
      latitude: 11.1523,
    );

    setUp(() {
      sessionManager = FakeSessionManager();
      sessionManager.setUser(studentUser);

      fakeLandmarkRepo = FakeLandmarkRepository();
      fakeLandmarkRepo.mockLandmarks = [landmarkSenate];
      fakeQuoteRepo = FakeQuoteRepository();
      fakeRideRepo = FakeRideRepository();

      bookingProvider = PassengerBookingProvider(
        landmarkRepository: fakeLandmarkRepo,
        quoteRepository: fakeQuoteRepo,
        rideRepository: fakeRideRepo,
        sessionManager: sessionManager,
      );
    });

    Widget createWidgetUnderTest() {
      const config = AppConfig(
        apiBaseUrl: 'http://localhost:5000/api/v1',
        socketBaseUrl: 'http://localhost:5000',
      );
      final secureStorage = MockSecureStorageService();
      final guestStorage = MockInMemoryStorageService();
      final apiClient =
          ApiClient(config: config, storageService: secureStorage);

      return MultiProvider(
        providers: [
          Provider<AppConfig>.value(value: config),
          Provider<ISecureStorageService>.value(value: secureStorage),
          Provider<IGuestStorageService>.value(value: guestStorage),
          Provider<ApiClient>.value(value: apiClient),
          ChangeNotifierProvider<SessionManager>.value(value: sessionManager),
          ChangeNotifierProvider<PassengerBookingProvider>.value(
              value: bookingProvider),
        ],
        child: const MaterialApp(
          home: PassengerHomeScreen(),
        ),
      );
    }

    testWidgets('Renders passenger greeting, student matric, and campus zones',
        (WidgetTester tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(find.text('Amina Bello'), findsOneWidget);
      expect(find.text('U22CS1020'), findsOneWidget);
      expect(find.text('Campus Zone'), findsOneWidget);
      expect(find.text('Samaru Campus'), findsOneWidget);
      expect(find.text('Kongo Campus'), findsOneWidget);
    });

    testWidgets('Campus zone toggle updates selected campus',
        (WidgetTester tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(bookingProvider.selectedCampus, 'SAMARU');

      // Tap Kongo Campus button
      await tester.tap(find.text('Kongo Campus'));
      await tester.pumpAndSettle();

      expect(bookingProvider.selectedCampus, 'KONGO');
    });

    testWidgets('Renders landmark selectors for pickup and destination',
        (WidgetTester tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(find.text('PICKUP LOCATION'), findsOneWidget);
      expect(find.text('Tap to choose pickup landmark'), findsOneWidget);
      expect(find.text('DESTINATION LOCATION'), findsOneWidget);
      expect(find.text('Tap to choose destination landmark'), findsOneWidget);
    });

    testWidgets(
        'Initial Samaru load and repeated selector opens show landmarks',
        (WidgetTester tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(fakeLandmarkRepo.requestedCampuses, ['SAMARU']);
      await tester.tap(find.text('Tap to choose pickup landmark'));
      await tester.pumpAndSettle();
      expect(find.text('Senate Building'), findsOneWidget);
      await tester.tap(find.byTooltip('Close landmark selector'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Tap to choose pickup landmark'));
      await tester.pumpAndSettle();
      expect(find.text('Senate Building'), findsOneWidget);
      expect(fakeLandmarkRepo.requestedCampuses, ['SAMARU']);
    });

    testWidgets('Kongo selection loads and shows Kongo landmarks on launch',
        (WidgetTester tester) async {
      fakeLandmarkRepo.mockLandmarks = [
        const LandmarkModel(
          id: 'lm_kongo_gate',
          code: 'KONGO_GATE',
          name: 'Kongo Main Gate',
          campus: 'KONGO',
          longitude: 7.7123,
          latitude: 11.0789,
        ),
      ];
      bookingProvider.setCampus('KONGO');

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();
      expect(fakeLandmarkRepo.requestedCampuses, ['KONGO']);
      await tester.tap(find.text('Tap to choose pickup landmark'));
      await tester.pumpAndSettle();
      expect(find.text('Kongo Main Gate'), findsOneWidget);
    });

    testWidgets(
        'Landmark fetch failure offers retry without showing empty picker',
        (WidgetTester tester) async {
      fakeLandmarkRepo.shouldThrow = true;
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(find.text('Network error'), findsOneWidget);
      expect(find.text('Retry loading landmarks'), findsOneWidget);
      expect(find.text('Tap to choose pickup landmark'), findsNothing);

      fakeLandmarkRepo.shouldThrow = false;
      await tester.tap(find.text('Retry loading landmarks'));
      await tester.pumpAndSettle();

      expect(find.text('Tap to choose pickup landmark'), findsOneWidget);
      expect(fakeLandmarkRepo.requestedCampuses, ['SAMARU', 'SAMARU']);
    });

    testWidgets(
        'Renders vehicle type selectors and enforces Motorcycle neutral unavailable state',
        (WidgetTester tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(find.text('Tricycle'), findsOneWidget);
      expect(find.text('Car'), findsOneWidget);
      expect(find.text('Motorcycle'), findsOneWidget);
      expect(find.text('Currently unavailable'), findsOneWidget);

      // Tap Motorcycle option
      await tester.ensureVisible(find.text('Motorcycle'));
      await tester.tap(find.text('Motorcycle'));
      await tester.pump();

      // Verify neutral availability snackbar
      expect(
        find.text('Motorcycle service is currently unavailable.'),
        findsOneWidget,
      );
    });

    testWidgets('Renders active ride banner when active trip exists in session',
        (WidgetTester tester) async {
      const activeRide = RideModel(
        id: 'ride_active_1',
        rideCode: 'ABU-RIDE-20261030-001',
        status: 'DRIVER_ASSIGNED',
        driverId: 'drv_1',
        pickup: RideLandmarkPoint(name: 'Samaru North Gate', campus: 'SAMARU'),
        destination:
            RideLandmarkPoint(name: 'Senate Building', campus: 'SAMARU'),
        fareAmount: 350.0,
        fareCurrency: 'NGN',
        vehicleCategory: 'CAR',
        driverInfo: {'name': 'Ibrahim Driver'},
      );

      sessionManager.setActiveRide(activeRide);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(find.text('Active Ride (ABU-RIDE-20261030-001)'), findsOneWidget);
      expect(find.text('Pickup: Samaru North Gate'), findsOneWidget);
      expect(find.text('Destination: Senate Building'), findsOneWidget);
      expect(find.text('Fare: ₦350 (CAR)'), findsOneWidget);
      expect(find.text('Driver: Ibrahim Driver'), findsOneWidget);
      expect(find.text('Cancel Ride'), findsOneWidget);
    });
  });
}
