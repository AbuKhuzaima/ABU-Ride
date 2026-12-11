import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:abu_ride_mobile/core/theme/app_theme.dart';
import 'package:abu_ride_mobile/data/models/active_ride_model.dart';
import 'package:abu_ride_mobile/data/models/driver_earnings_model.dart';
import 'package:abu_ride_mobile/data/models/driver_navigation_route_model.dart';
import 'package:abu_ride_mobile/data/models/driver_profile_model.dart';
import 'package:abu_ride_mobile/data/models/user_model.dart';
import 'package:abu_ride_mobile/data/repositories/driver_repository.dart';
import 'package:abu_ride_mobile/data/repositories/ride_repository.dart';
import 'package:abu_ride_mobile/features/auth/session_manager.dart';
import 'package:abu_ride_mobile/features/driver/driver_provider.dart';
import 'package:abu_ride_mobile/features/driver/presentation/widgets/driver_earnings_card.dart';
import 'package:abu_ride_mobile/features/history/presentation/history_screen.dart';
import 'package:abu_ride_mobile/features/history/presentation/widgets/rating_dialog.dart';
import 'package:abu_ride_mobile/features/profile/presentation/profile_screen.dart';
import 'package:abu_ride_mobile/shared/widgets/cancellation_dialog.dart';

// --- Mocks ---

class MockRideRepository implements IRideRepository {
  List<RideModel> historyRides = [];
  Map<String, dynamic>? lastSubmittedRating;
  String? lastCancelledReason;

  @override
  Future<RideModel> bookRide({
    required String quoteId,
    required String idempotencyKey,
    String? notes,
    String? pickupInstructions,
    String? guestToken,
    String? passengerName,
    String? passengerPhone,
  }) =>
      throw UnimplementedError();

  @override
  Future<RideModel> getRideDetails(String rideId, {String? guestToken}) async {
    return historyRides.firstWhere((r) => r.id == rideId,
        orElse: () => throw Exception('Not found'));
  }

  @override
  Future<RideModel> cancelRide(String rideId,
      {String? reason, String? guestToken}) async {
    lastCancelledReason = reason;
    return historyRides.firstWhere((r) => r.id == rideId);
  }

  @override
  Future<List<RideModel>> getRideHistory({
    String? role,
    int limit = 20,
    int skip = 0,
    String? guestToken,
  }) async {
    return historyRides;
  }

  @override
  Future<Map<String, dynamic>> submitRating({
    required String rideId,
    required int stars,
    String? feedback,
  }) async {
    lastSubmittedRating = {
      'ride_id': rideId,
      'stars': stars,
      'feedback': feedback,
    };
    return {
      'message': 'Rating submitted successfully.',
      'rating': {'stars': stars, 'feedback': feedback},
    };
  }
}

class MockDriverRepository implements IDriverRepository {
  DriverEarningsModel mockEarnings = const DriverEarningsModel(
    driverId: 'driver_001',
    totalCompletedTrips: 18,
    totalGrossFares: 7200.0,
    todayCompletedTrips: 4,
    todayGrossFares: 1600.0,
    ratingAverage: 4.8,
    ratingCount: 12,
  );

  @override
  Future<DriverProfileModel> getDriverProfile() async =>
      throw UnimplementedError();
  @override
  Future<bool> setAvailability(bool isAvailable) async => isAvailable;
  @override
  Future<List<RideModel>> getAvailableOffers() async => [];
  @override
  Future<RideModel> acceptRide(String rideId) async =>
      throw UnimplementedError();
  @override
  Future<RideModel> reportArrival(String rideId,
          {required double latitude,
          required double longitude,
          DateTime? timestamp}) async =>
      throw UnimplementedError();
  @override
  Future<void> updateDriverLocation(
          {required double latitude,
          required double longitude,
          double? heading,
          double? speed,
          DateTime? timestamp}) async =>
      {};
  @override
  Future<DriverNavigationRoute> getNavigationRoute({
    required String rideId,
    required double latitude,
    required double longitude,
  }) async =>
      throw UnimplementedError();
  @override
  Future<RideModel> startTrip(String rideId) async =>
      throw UnimplementedError();
  @override
  Future<RideModel> completeTrip(String rideId) async =>
      throw UnimplementedError();
  @override
  Future<RideModel> cancelTrip(String rideId, {String? reason}) async =>
      throw UnimplementedError();
  @override
  Future<DriverEarningsModel> getEarnings() async => mockEarnings;
  @override
  Future<List<RideModel>> getTripHistory(
          {int limit = 20, int skip = 0}) async =>
      [];
}

class MockSessionManager extends ChangeNotifier implements SessionManager {
  UserModel? _user;
  final DriverProfileModel? _profile;
  final String _mode = 'passenger';

  MockSessionManager({UserModel? user, DriverProfileModel? profile})
      : _user = user,
        _profile = profile;

  @override
  UserModel? get currentUser => _user;
  @override
  DriverProfileModel? get driverProfile => _profile;
  @override
  RideModel? get activeRide => null;
  @override
  String get activeMode => _mode;
  @override
  String? get errorMessage => null;
  @override
  bool get isAuthenticated => _user != null;
  @override
  bool get isDriverRole => _user?.isDriver == true;
  @override
  bool get isApprovedDriver => _profile != null && _profile.isApproved;
  @override
  bool get isInDriverMode => _mode == 'driver' && isApprovedDriver;
  @override
  SessionStatus get status => SessionStatus.authenticated;

  @override
  Future<bool> updateProfile(
      {String? fullName, String? campusResidence, String? department}) async {
    if (_user != null) {
      _user = _user!.copyWith(
        fullName: fullName,
        campusResidence: campusResidence,
        department: department,
      );
      notifyListeners();
      return true;
    }
    return false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final sampleCompletedRide = RideModel(
    id: 'ride_comp_001',
    rideCode: 'RIDE-1234',
    status: 'COMPLETED',
    passengerId: 'p_1',
    driverId: 'd_1',
    pickup: const RideLandmarkPoint(name: 'Senate Building', campus: 'SAMARU'),
    destination:
        const RideLandmarkPoint(name: 'Faculty of Science', campus: 'SAMARU'),
    fareAmount: 400.0,
    fareCurrency: 'NGN',
    vehicleCategory: 'TRICYCLE',
    driverInfo: const {'name': 'Garba Driver', 'phone': '+2348011112222'},
    vehicleInfo: const {'plate_number': 'KBL-892-XA'},
    createdAt: DateTime(2026, 11, 10, 10, 30),
    completedAt: DateTime(2026, 11, 10, 10, 45),
  );

  final sampleCancelledRide = RideModel(
    id: 'ride_canc_002',
    rideCode: 'RIDE-5678',
    status: 'CANCELLED',
    passengerId: 'p_1',
    pickup: const RideLandmarkPoint(name: 'Suleiman Hall', campus: 'SAMARU'),
    destination:
        const RideLandmarkPoint(name: 'Aminu Kano Hall', campus: 'SAMARU'),
    fareAmount: 300.0,
    fareCurrency: 'NGN',
    vehicleCategory: 'TRICYCLE',
    cancellationReason: 'Driver taking longer than expected',
    createdAt: DateTime(2026, 11, 10, 9, 15),
    cancelledAt: DateTime(2026, 11, 10, 9, 22),
  );

  group('Milestone 5.3 UX & Experience Tests', () {
    testWidgets(
        'CancellationReasonDialog displays options and returns confirmed reason',
        (tester) async {
      String? returnedReason;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  returnedReason =
                      await CancellationReasonDialog.show(ctx, isDriver: false);
                },
                child: const Text('Open Dialog'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Dialog'));
      await tester.pumpAndSettle();

      expect(find.text('Cancel Ride Request'), findsOneWidget);
      expect(find.text('Driver taking longer than expected'), findsOneWidget);
      expect(find.text('Plans changed / booked by mistake'), findsOneWidget);

      // Select 'Plans changed / booked by mistake'
      await tester.tap(find.text('Plans changed / booked by mistake'));
      await tester.pumpAndSettle();

      // Tap Confirm Cancel
      await tester.tap(find.text('Confirm Cancel'));
      await tester.pumpAndSettle();

      expect(returnedReason, equals('Plans changed / booked by mistake'));
    });

    testWidgets(
        'RatingDialog presents 5 stars, enters feedback and submits to repository',
        (tester) async {
      final mockRepo = MockRideRepository();
      bool? dialogResult;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  dialogResult = await RatingDialog.show(
                    context: ctx,
                    rideId: 'ride_comp_001',
                    rideRepository: mockRepo,
                    driverName: 'Garba Driver',
                  );
                },
                child: const Text('Open Rating'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Rating'));
      await tester.pumpAndSettle();

      expect(find.text('Rate Campus Trip'), findsOneWidget);
      expect(find.text('How was your transit experience with Garba Driver?'),
          findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);

      // Enter feedback
      await tester.enterText(
          find.byType(TextField), 'Very smooth and punctual ride!');
      await tester.pumpAndSettle();

      // Submit Rating
      await tester.tap(find.text('Submit Rating'));
      await tester.pumpAndSettle();

      expect(dialogResult, isTrue);
      expect(mockRepo.lastSubmittedRating, isNotNull);
      expect(mockRepo.lastSubmittedRating!['ride_id'], equals('ride_comp_001'));
      expect(mockRepo.lastSubmittedRating!['stars'], equals(5));
      expect(mockRepo.lastSubmittedRating!['feedback'],
          equals('Very smooth and punctual ride!'));
    });

    testWidgets(
        'DriverEarningsCard renders gross recorded fares, trip counts, rating and notice',
        (tester) async {
      final mockDriverRepo = MockDriverRepository();
      final mockSession = MockSessionManager(
        user: const UserModel(
          id: 'driver_001',
          email: 'garba.driver@abu.edu.ng',
          fullName: 'Garba Driver',
          phone: '+2348011112222',
          role: 'DRIVER',
        ),
      );
      final driverProvider = DriverProvider(
        driverRepository: mockDriverRepo,
        sessionManager: mockSession,
      );
      await driverProvider.loadEarnings();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: DriverEarningsCard(driverProvider: driverProvider),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Gross Recorded Fares'), findsOneWidget);
      expect(find.text('₦7200'), findsOneWidget); // Total
      expect(find.text('₦1600'), findsOneWidget); // Today
      expect(find.text('18'), findsOneWidget); // All-time trips
      expect(find.text('4.8 ★'), findsOneWidget); // Rating avg
      expect(find.text('12 reviews'), findsOneWidget);
      expect(find.textContaining('commission deductions'), findsOneWidget);
    });

    testWidgets(
        'HistoryScreen renders trip cards, status filtering, and opens TripDetailSheet',
        (tester) async {
      final mockRepo = MockRideRepository();
      mockRepo.historyRides = [sampleCompletedRide, sampleCancelledRide];

      final mockSession = MockSessionManager(
        user: const UserModel(
          id: 'student_001',
          email: 'aliyu@abu.edu.ng',
          fullName: 'Aliyu Student',
          phone: '+2348011223344',
          role: 'PASSENGER',
        ),
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<IRideRepository>.value(value: mockRepo),
            ChangeNotifierProvider<SessionManager>.value(value: mockSession),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const HistoryScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Both rides shown under 'All Trips'
      expect(find.text('Senate Building'), findsOneWidget);
      expect(find.text('Suleiman Hall'), findsOneWidget);
      expect(find.text('₦400'), findsOneWidget);
      expect(find.text('₦300'), findsOneWidget);

      // Filter by 'Cancelled'
      await tester.tap(find.text('Cancelled'));
      await tester.pumpAndSettle();

      expect(find.text('Senate Building'), findsNothing);
      expect(find.text('Suleiman Hall'), findsOneWidget);

      // Filter by 'Completed'
      await tester.tap(find.text('Completed'));
      await tester.pumpAndSettle();

      expect(find.text('Senate Building'), findsOneWidget);
      expect(find.text('Suleiman Hall'), findsNothing);

      // Tap card to open TripDetailSheet
      await tester.tap(find.text('Senate Building'));
      await tester.pumpAndSettle();

      expect(find.text('Trip RIDE-1234'), findsOneWidget);
      expect(find.text('Recorded Trip Fare'), findsOneWidget);
      expect(find.text('Rate This Driver'), findsOneWidget);
    });

    testWidgets(
        'ProfileScreen shows Institutional Credentials, Edit Profile dialog, and View Ride History',
        (tester) async {
      final mockSession = MockSessionManager(
        user: const UserModel(
          id: 'student_001',
          email: 'aliyu@abu.edu.ng',
          fullName: 'Aliyu Student',
          phone: '+2348011223344',
          role: 'PASSENGER',
          department: 'Computer Science',
          campusResidence: 'Suleiman Hall Room 12',
        ),
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<SessionManager>.value(
          value: mockSession,
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            routes: {
              '/history': (ctx) =>
                  const Scaffold(body: Text('History Route Reached')),
            },
            home: const ProfileScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Institutional Credentials'), findsOneWidget);
      expect(find.text('aliyu@abu.edu.ng'), findsOneWidget);
      expect(find.text('Computer Science'), findsOneWidget);
      expect(find.text('Suleiman Hall Room 12'), findsOneWidget);
      expect(find.text('Edit Profile'), findsOneWidget);

      // Scroll to reveal View Ride History card
      await tester.scrollUntilVisible(find.text('View Ride History'), 100);
      await tester.pumpAndSettle();

      expect(find.text('View Ride History'), findsOneWidget);

      // Tap View Ride History
      await tester.tap(find.text('View Ride History'));
      await tester.pumpAndSettle();

      expect(find.text('History Route Reached'), findsOneWidget);
    });
  });
}
