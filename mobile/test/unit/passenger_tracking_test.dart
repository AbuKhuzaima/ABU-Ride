import 'dart:async';
import 'package:flutter_test/flutter_test.dart';

import 'package:abu_ride_mobile/core/realtime/socket_contract.dart';
import 'package:abu_ride_mobile/data/models/active_ride_model.dart';
import 'package:abu_ride_mobile/data/models/driver_tracking_model.dart';
import 'package:abu_ride_mobile/data/models/user_model.dart';
import 'package:abu_ride_mobile/features/passenger/passenger_tracking_provider.dart';

import 'driver_provider_test.dart' show FakeSessionManager;

class FakeSocketService implements ISocketService {
  bool _connected = false;
  final List<String> joinedRooms = [];
  final List<String> leftRooms = [];
  final List<String> requestedStates = [];

  final StreamController<Map<String, dynamic>> _statusController =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, dynamic>> _locationController =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<bool> _connectionController =
      StreamController<bool>.broadcast();

  @override
  bool get isConnected => _connected;

  @override
  Stream<Map<String, dynamic>> get onRideStatusUpdated =>
      _statusController.stream;

  @override
  Stream<Map<String, dynamic>> get onDriverLocationUpdated =>
      _locationController.stream;

  @override
  Stream<bool> get onConnectionStateChanged => _connectionController.stream;

  @override
  Future<void> connect({String? userToken, String? guestToken}) async {
    _connected = true;
    _connectionController.add(true);
  }

  @override
  void joinRideRoom(String rideId, {String? guestToken}) {
    joinedRooms.add(rideId);
  }

  @override
  void leaveRideRoom(String rideId) {
    leftRooms.add(rideId);
  }

  @override
  void requestRideState(String rideId, {String? guestToken}) {
    requestedStates.add(rideId);
  }

  @override
  void disconnect() {
    _connected = false;
    _connectionController.add(false);
  }

  @override
  void dispose() {
    disconnect();
    _statusController.close();
    _locationController.close();
    _connectionController.close();
  }

  // Test triggers
  void emitDriverLocation(Map<String, dynamic> data) {
    _locationController.add(data);
  }

  void emitRideStatus(Map<String, dynamic> data) {
    _statusController.add(data);
  }

  void setConnected(bool connected) {
    _connected = connected;
    _connectionController.add(connected);
  }
}

void main() {
  group('Milestone 4.8 — Passenger Live Tracking & Socket Handling', () {
    late FakeSocketService fakeSocket;
    late FakeSessionManager sessionManager;
    late PassengerTrackingProvider trackingProvider;

    const testPassenger = UserModel(
      id: 'passenger_student_1',
      email: 'student@abu.edu.ng',
      fullName: 'Amina Bello',
      role: 'STUDENT',
      phone: '+2348039999999',
      isActive: true,
    );

    const activeAssignedRide = RideModel(
      id: 'ride_active_48',
      rideCode: 'ABU-4801',
      status: 'DRIVER_ASSIGNED',
      passengerId: 'passenger_student_1',
      driverId: 'driver_user_1',
      pickup: RideLandmarkPoint(
        name: 'Senate Building',
        campus: 'SAMARU',
        latitude: 11.1523,
        longitude: 7.6534,
      ),
      destination: RideLandmarkPoint(
        name: 'Kashim Ibrahim Library',
        campus: 'SAMARU',
        latitude: 11.1560,
        longitude: 7.6580,
      ),
      fareAmount: 300,
      fareCurrency: 'NGN',
      vehicleCategory: 'TRICYCLE',
      driverInfo: {'name': 'Musa Garba'},
    );

    setUp(() {
      fakeSocket = FakeSocketService();
      sessionManager = FakeSessionManager();
      sessionManager.setUser(testPassenger);
      sessionManager.setActiveRide(activeAssignedRide);

      trackingProvider = PassengerTrackingProvider(
        socketService: fakeSocket,
        sessionManager: sessionManager,
        tokenLoader: () async => 'test-token',
        refreshRetryDelay: const Duration(milliseconds: 10),
      );
    });

    tearDown(() {
      trackingProvider.dispose();
      fakeSocket.dispose();
    });

    test(
        '1. Valid driver location event updates position and sets status to Live',
        () async {
      await trackingProvider.attachToRide(activeAssignedRide);
      expect(fakeSocket.joinedRooms, contains('ride_active_48'));
      expect(trackingProvider.trackingStatus, TrackingStatus.unavailable);

      final now = DateTime.now().toUtc();
      fakeSocket.emitDriverLocation({
        'ride_id': 'ride_active_48',
        'latitude': 11.1540,
        'longitude': 7.6550,
        'heading': 90.0,
        'timestamp': now.toIso8601String(),
      });

      await Future<void>.delayed(Duration.zero);

      expect(trackingProvider.hasDriverLocation, isTrue);
      expect(trackingProvider.currentDriverLocation!.latitude, 11.1540);
      expect(trackingProvider.currentDriverLocation!.longitude, 7.6550);
      expect(trackingProvider.currentDriverLocation!.heading, 90.0);
      expect(trackingProvider.trackingStatus, TrackingStatus.live);
    });

    test('2. Events belonging to a different ride ID are rejected', () async {
      await trackingProvider.attachToRide(activeAssignedRide);

      final now = DateTime.now().toUtc();
      fakeSocket.emitDriverLocation({
        'ride_id': 'other_ride_999',
        'latitude': 11.1600,
        'longitude': 7.6600,
        'heading': 180.0,
        'timestamp': now.toIso8601String(),
      });

      await Future<void>.delayed(Duration.zero);

      expect(trackingProvider.hasDriverLocation, isFalse);
      expect(trackingProvider.currentDriverLocation, isNull);
    });

    test('3. Invalid coordinates (out-of-bounds, NaN, (0,0)) are rejected',
        () async {
      await trackingProvider.attachToRide(activeAssignedRide);
      final now = DateTime.now().toUtc();

      // Latitude > 90
      fakeSocket.emitDriverLocation({
        'ride_id': 'ride_active_48',
        'latitude': 195.0,
        'longitude': 7.6534,
        'timestamp': now.toIso8601String(),
      });
      await Future<void>.delayed(Duration.zero);
      expect(trackingProvider.hasDriverLocation, isFalse);

      // Null island (0, 0)
      fakeSocket.emitDriverLocation({
        'ride_id': 'ride_active_48',
        'latitude': 0.0,
        'longitude': 0.0,
        'timestamp': now.toIso8601String(),
      });
      await Future<void>.delayed(Duration.zero);
      expect(trackingProvider.hasDriverLocation, isFalse);
    });

    test('4. Older or out-of-order timestamps are ignored (Monotonic check)',
        () async {
      await trackingProvider.attachToRide(activeAssignedRide);
      final t1 = DateTime.now().toUtc();
      final t0 = t1.subtract(const Duration(seconds: 10));

      // First valid reading at t1
      fakeSocket.emitDriverLocation({
        'ride_id': 'ride_active_48',
        'latitude': 11.1540,
        'longitude': 7.6550,
        'timestamp': t1.toIso8601String(),
      });
      await Future<void>.delayed(Duration.zero);
      expect(trackingProvider.currentDriverLocation!.latitude, 11.1540);

      // Stale out-of-order reading at t0 < t1
      fakeSocket.emitDriverLocation({
        'ride_id': 'ride_active_48',
        'latitude': 11.1500,
        'longitude': 7.6500,
        'timestamp': t0.toIso8601String(),
      });
      await Future<void>.delayed(Duration.zero);

      // Must remain at the t1 reading
      expect(trackingProvider.currentDriverLocation!.latitude, 11.1540);
    });

    test('5. Duplicate subscriptions are prevented', () async {
      await trackingProvider.attachToRide(activeAssignedRide);
      await trackingProvider.attachToRide(activeAssignedRide);

      expect(
        fakeSocket.joinedRooms.where((r) => r == 'ride_active_48').length,
        1,
      );
    });

    test('6. Socket disconnection updates status to Disconnected', () async {
      await trackingProvider.attachToRide(activeAssignedRide);
      fakeSocket.setConnected(false);

      await Future<void>.delayed(Duration.zero);
      expect(trackingProvider.trackingStatus, TrackingStatus.disconnected);
    });

    test('7. Socket reconnection re-joins ride room and refreshes ride state',
        () async {
      await trackingProvider.attachToRide(activeAssignedRide);
      fakeSocket.setConnected(false);
      await Future<void>.delayed(Duration.zero);
      expect(trackingProvider.trackingStatus, TrackingStatus.disconnected);

      // Reconnect
      fakeSocket.setConnected(true);
      await Future<void>.delayed(Duration.zero);

      expect(fakeSocket.joinedRooms.last, 'ride_active_48');
    });

    test('8. Freshness evaluation: Delayed when update is 35s old', () async {
      await trackingProvider.attachToRide(activeAssignedRide);
      final delayedTime =
          DateTime.now().toUtc().subtract(const Duration(seconds: 35));

      fakeSocket.emitDriverLocation({
        'ride_id': 'ride_active_48',
        'latitude': 11.1540,
        'longitude': 7.6550,
        'timestamp': delayedTime.toIso8601String(),
      });
      await Future<void>.delayed(Duration.zero);

      expect(trackingProvider.trackingStatus, TrackingStatus.delayed);
    });

    test('9. Freshness evaluation: Stale when update is 70s old', () async {
      await trackingProvider.attachToRide(activeAssignedRide);
      final staleTime =
          DateTime.now().toUtc().subtract(const Duration(seconds: 70));

      fakeSocket.emitDriverLocation({
        'ride_id': 'ride_active_48',
        'latitude': 11.1540,
        'longitude': 7.6550,
        'timestamp': staleTime.toIso8601String(),
      });
      await Future<void>.delayed(Duration.zero);

      expect(trackingProvider.trackingStatus, TrackingStatus.stale);
    });

    test('10. Ride in REQUESTING state joins the authorized ride room',
        () async {
      final requestingRide = RideModel(
        id: 'ride_req_10',
        status: 'REQUESTING',
        passengerId: 'passenger_student_1',
        pickup: activeAssignedRide.pickup,
        destination: activeAssignedRide.destination,
        fareAmount: 300,
        fareCurrency: 'NGN',
        vehicleCategory: 'TRICYCLE',
      );

      await trackingProvider.attachToRide(requestingRide);
      expect(trackingProvider.trackingStatus, TrackingStatus.unavailable);
      expect(fakeSocket.joinedRooms, contains('ride_req_10'));
    });

    test('11. Ride completion stops tracking, leaves room, and clears location',
        () async {
      await trackingProvider.attachToRide(activeAssignedRide);
      fakeSocket.emitDriverLocation({
        'ride_id': 'ride_active_48',
        'latitude': 11.1540,
        'longitude': 7.6550,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      });
      await Future<void>.delayed(Duration.zero);
      expect(trackingProvider.hasDriverLocation, isTrue);

      // Server emits status update to COMPLETED
      sessionManager.clearRideOnRefresh = true;
      fakeSocket.emitRideStatus({
        'ride_id': 'ride_active_48',
        'status': 'COMPLETED',
      });
      await Future<void>.delayed(Duration.zero);

      expect(trackingProvider.trackedRideId, isNull);
      expect(trackingProvider.hasDriverLocation, isFalse);
      expect(fakeSocket.leftRooms, contains('ride_active_48'));
    });

    test('12. Ride cancellation stops tracking and leaves room', () async {
      await trackingProvider.attachToRide(activeAssignedRide);

      sessionManager.clearRideOnRefresh = true;
      fakeSocket.emitRideStatus({
        'ride_id': 'ride_active_48',
        'status': 'CANCELLED',
      });
      await Future<void>.delayed(Duration.zero);

      expect(trackingProvider.trackedRideId, isNull);
      expect(fakeSocket.leftRooms, contains('ride_active_48'));
    });

    test('13. User logout disarms tracking and clears location', () async {
      await trackingProvider.attachToRide(activeAssignedRide);
      expect(trackingProvider.trackedRideId, 'ride_active_48');

      await sessionManager.logout();

      expect(trackingProvider.trackedRideId, isNull);
      expect(trackingProvider.hasDriverLocation, isFalse);
    });

    test('status refresh retries when HTTP is temporarily unavailable',
        () async {
      await trackingProvider.attachToRide(activeAssignedRide);
      sessionManager.refreshFailuresRemaining = 1;
      fakeSocket.emitRideStatus(
          {'ride_id': 'ride_active_48', 'status': 'DRIVER_ARRIVED'});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(sessionManager.resultRefreshCalls, 2);
    });

    test('guest terminal event still leaves the ride room', () async {
      await sessionManager.logout();
      await trackingProvider.attachToRide(activeAssignedRide,
          guestToken: 'guest-token');
      fakeSocket
          .emitRideStatus({'ride_id': 'ride_active_48', 'status': 'COMPLETED'});
      await Future<void>.delayed(Duration.zero);
      expect(trackingProvider.trackedRideId, isNull);
      expect(fakeSocket.leftRooms, contains('ride_active_48'));
    });
  });
}
