import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../core/realtime/socket_contract.dart';
import '../../core/storage/guest_storage_service.dart';
import '../../data/models/active_ride_model.dart';
import '../../data/models/driver_tracking_model.dart';
import '../auth/session_manager.dart';

/// State manager for passenger live ride tracking and real-time driver telemetry.
/// Coordinates Socket.IO room subscription, coordinate and freshness validation,
/// socket reconnect recovery, and ride lifecycle tracking.
class PassengerTrackingProvider extends ChangeNotifier {
  final ISocketService socketService;
  final SessionManager sessionManager;
  final IGuestStorageService? guestStorage;
  final Future<String?> Function()? tokenLoader;
  final Duration refreshRetryDelay;

  StreamSubscription<Map<String, dynamic>>? _locationSubscription;
  StreamSubscription<Map<String, dynamic>>? _statusSubscription;
  StreamSubscription<bool>? _connectionSubscription;
  Timer? _freshnessTimer;
  Timer? _refreshRetryTimer;
  int _refreshGeneration = 0;

  String? _trackedRideId;
  DriverLocationUpdate? _currentDriverLocation;
  DateTime? _lastAcceptedTimestamp;
  TrackingStatus _trackingStatus = TrackingStatus.unavailable;
  bool _isDisposed = false;
  bool _wasDisconnected = false;

  PassengerTrackingProvider({
    required this.socketService,
    required this.sessionManager,
    this.guestStorage,
    this.tokenLoader,
    this.refreshRetryDelay = const Duration(seconds: 2),
  }) {
    _initSocketSubscriptions();
    sessionManager.addListener(_onSessionChanged);
  }

  // Getters
  TrackingStatus get trackingStatus => _trackingStatus;
  DriverLocationUpdate? get currentDriverLocation => _currentDriverLocation;
  String? get trackedRideId => _trackedRideId;
  bool get hasDriverLocation =>
      _currentDriverLocation != null &&
      _currentDriverLocation!.isValidCoordinates;
  bool get isLive => _trackingStatus == TrackingStatus.live;
  bool get isDelayed => _trackingStatus == TrackingStatus.delayed;
  bool get isStale => _trackingStatus == TrackingStatus.stale;
  bool get isDisconnected => _trackingStatus == TrackingStatus.disconnected;
  bool get isUnavailable => _trackingStatus == TrackingStatus.unavailable;

  void _initSocketSubscriptions() {
    _locationSubscription =
        socketService.onDriverLocationUpdated.listen(_handleLocationUpdate);
    _statusSubscription =
        socketService.onRideStatusUpdated.listen(_handleStatusUpdate);
    _connectionSubscription =
        socketService.onConnectionStateChanged.listen(_handleConnectionChange);
  }

  void _onSessionChanged() {
    final activeRide = sessionManager.activeRide;
    if (activeRide == null || activeRide.isTerminal) {
      if (_trackedRideId != null) {
        stopTracking();
      }
    } else if (activeRide.id != _trackedRideId) {
      attachToRide(activeRide);
    } else {
      // Same ride, but check if state transitioned to terminal
      if (activeRide.isTerminal) {
        stopTracking();
      }
    }
  }

  /// Begins real-time tracking for an active ride.
  /// Prevents duplicate subscription if already tracking this ride.
  Future<void> attachToRide(
    RideModel ride, {
    String? userToken,
    String? guestToken,
  }) async {
    if (_isDisposed) return;

    // Guard: Terminal rides cannot be tracked
    if (ride.isTerminal) {
      stopTracking();
      return;
    }

    // Already tracking this ride with active room subscription
    if (_trackedRideId == ride.id) {
      return;
    }

    // Unsubscribe from previous ride if different
    if (_trackedRideId != null && _trackedRideId != ride.id) {
      socketService.leaveRideRoom(_trackedRideId!);
    }

    _trackedRideId = ride.id;
    _currentDriverLocation = null;
    _lastAcceptedTimestamp = null;

    // Subscribe while requesting too: assignment is delivered to this room.
    _trackingStatus = socketService.isConnected
        ? TrackingStatus.unavailable
        : TrackingStatus.disconnected;
    notifyListeners();

    // Connect socket if needed
    var effectiveGuestToken = guestToken;
    if (effectiveGuestToken == null &&
        !sessionManager.isAuthenticated &&
        guestStorage != null) {
      final saved = await guestStorage!.getGuestBookingSession();
      if (saved?['ride_id'] == ride.id) {
        effectiveGuestToken = saved?['guest_token'];
      }
    }
    if (!socketService.isConnected) {
      final token = userToken ??
          (effectiveGuestToken == null
              ? await (tokenLoader?.call() ??
                  sessionManager.storageService.getAuthToken())
              : null);
      if (_isDisposed || _trackedRideId != ride.id) return;
      await socketService.connect(
        userToken: token,
        guestToken: effectiveGuestToken,
      );
    }

    if (_isDisposed || _trackedRideId != ride.id) return;

    // Join authorized ride room
    socketService.joinRideRoom(ride.id, guestToken: effectiveGuestToken);

    // Start periodic freshness evaluation
    _startFreshnessTimer();
  }

  /// Processes incoming `driver_location_updated` Socket.IO events with strict validation.
  void _handleLocationUpdate(Map<String, dynamic> data) {
    if (_isDisposed || _trackedRideId == null) return;

    final update = DriverLocationUpdate.fromJson(data);

    // Rule 1: Reject events belonging to a different ride
    if (update.rideId != _trackedRideId) {
      return;
    }

    // Rule 2: Validate coordinate bounds
    if (!update.isValidCoordinates) {
      return;
    }

    // Rule 3: Reject older or out-of-order location updates (Monotonic timestamp requirement)
    if (_lastAcceptedTimestamp != null &&
        update.timestamp.isBefore(_lastAcceptedTimestamp!)) {
      return;
    }

    // Accept update
    _currentDriverLocation = update;
    _lastAcceptedTimestamp = update.timestamp;

    // Evaluate freshness
    _updateFreshnessStatus();
    notifyListeners();
  }

  /// Processes incoming `ride_status_updated` Socket.IO events.
  void _handleStatusUpdate(Map<String, dynamic> data) {
    if (_isDisposed || _trackedRideId == null) return;

    final rideId = data['ride_id']?.toString();
    if (rideId != _trackedRideId) return;

    final status = data['status']?.toString();
    if (!sessionManager.isAuthenticated &&
        (status == 'COMPLETED' || status == 'CANCELLED')) {
      stopTracking();
      return;
    }

    // A socket can remain connected while HTTP is unavailable (for example,
    // when an ADB reverse mapping disappears). Retry until REST recovers.
    final generation = ++_refreshGeneration;
    _refreshRetryTimer?.cancel();
    unawaited(_refreshRideWithRetry(rideId!, generation));
    notifyListeners();
  }

  Future<void> _refreshRideWithRetry(String rideId, int generation) async {
    if (_isDisposed ||
        _trackedRideId != rideId ||
        generation != _refreshGeneration ||
        !sessionManager.isAuthenticated) {
      return;
    }
    final success = await sessionManager.refreshActiveRideWithResult();
    if (!success &&
        !_isDisposed &&
        _trackedRideId == rideId &&
        generation == _refreshGeneration) {
      _refreshRetryTimer = Timer(refreshRetryDelay, () {
        unawaited(_refreshRideWithRetry(rideId, generation));
      });
    }
  }

  /// Handles socket connection and disconnection transitions.
  void _handleConnectionChange(bool connected) {
    if (_isDisposed || _trackedRideId == null) return;

    if (connected) {
      if (_wasDisconnected) {
        // Re-join ride room on reconnect
        socketService.joinRideRoom(_trackedRideId!);
        // Refresh active ride from authoritative REST endpoint
        final generation = ++_refreshGeneration;
        _refreshRetryTimer?.cancel();
        unawaited(_refreshRideWithRetry(_trackedRideId!, generation));
        _wasDisconnected = false;
      }

      if (_currentDriverLocation != null) {
        _updateFreshnessStatus();
      } else {
        _trackingStatus = TrackingStatus.unavailable;
      }
    } else {
      _wasDisconnected = true;
      _trackingStatus = TrackingStatus.disconnected;
    }
    notifyListeners();
  }

  void _startFreshnessTimer() {
    _freshnessTimer?.cancel();
    _freshnessTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _evaluateFreshness(),
    );
  }

  void _evaluateFreshness() {
    if (_isDisposed || _trackedRideId == null) return;

    final prevStatus = _trackingStatus;
    _updateFreshnessStatus();

    if (_trackingStatus != prevStatus) {
      notifyListeners();
    }
  }

  void _updateFreshnessStatus() {
    if (!socketService.isConnected) {
      _trackingStatus = TrackingStatus.disconnected;
      return;
    }

    if (_currentDriverLocation == null) {
      _trackingStatus = TrackingStatus.unavailable;
      return;
    }

    final age = _currentDriverLocation!.ageSeconds(DateTime.now());
    if (age <= 30) {
      _trackingStatus = TrackingStatus.live;
    } else if (age <= 60) {
      _trackingStatus = TrackingStatus.delayed;
    } else {
      _trackingStatus = TrackingStatus.stale;
    }
  }

  /// Stops tracking, unsubscribes from the ride room, and clears location state.
  void stopTracking() {
    _refreshGeneration++;
    _refreshRetryTimer?.cancel();
    _refreshRetryTimer = null;
    if (_trackedRideId != null) {
      socketService.leaveRideRoom(_trackedRideId!);
      _trackedRideId = null;
    }
    _freshnessTimer?.cancel();
    _freshnessTimer = null;
    _currentDriverLocation = null;
    _lastAcceptedTimestamp = null;
    _wasDisconnected = false;
    _trackingStatus = TrackingStatus.unavailable;
    socketService.disconnect();
    notifyListeners();
  }

  @override
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;

    sessionManager.removeListener(_onSessionChanged);
    _freshnessTimer?.cancel();
    _refreshRetryTimer?.cancel();
    _freshnessTimer = null;
    _locationSubscription?.cancel();
    _statusSubscription?.cancel();
    _connectionSubscription?.cancel();

    if (_trackedRideId != null) {
      socketService.leaveRideRoom(_trackedRideId!);
      _trackedRideId = null;
    }

    super.dispose();
  }
}
