import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import '../../core/realtime/driver_offer_channel.dart';

import '../../core/errors/api_exception.dart';
import '../../core/location/location_service.dart';
import '../../data/models/active_ride_model.dart';
import '../../data/models/driver_earnings_model.dart';
import '../../data/models/driver_navigation_route_model.dart';
import '../../data/models/driver_profile_model.dart';
import '../../data/repositories/driver_repository.dart';
import '../auth/session_manager.dart';

/// Distinct categories of driver arrival reporting failures.
enum ArrivalFailureType {
  none,
  geofenceNotMet,
  accuracyTooLow,
  staleLocation,
  servicesDisabled,
  permissionDenied,
  timeout,
  other,
}

/// Central state manager for the driver experience: operational profile hydration,
/// shift availability toggling, dispatch offer discovery, native GPS arrival verification,
/// periodic location telemetry, and trip lifecycle actions.
class DriverProvider extends ChangeNotifier {
  final IDriverRepository driverRepository;
  final SessionManager sessionManager;
  final ILocationService locationService;

  /// Tightened arrival GPS accuracy threshold (metres).
  final double arrivalMaxAccuracyMeters;

  /// Arrival freshness threshold: maximum age permitted for an arrival reading.
  final Duration arrivalMaxAge;

  /// Telemetry accuracy tolerance (metres).
  final double telemetryMaxAccuracyMeters;

  /// Telemetry freshness: maximum age permitted for periodic location ticks.
  final Duration telemetryMaxAge;

  bool _isLoading = false;
  String? _errorMessage;

  bool _isTogglingAvailability = false;
  String? _availabilityError;

  bool _isLoadingOffers = false;
  List<RideModel> _availableOffers = [];
  String? _offersError;

  bool _isPerformingTripAction = false;
  String? _tripActionError;
  ArrivalFailureType _arrivalFailureType = ArrivalFailureType.none;
  double? _arrivalDistanceMeters;
  double? _arrivalMeasuredAccuracy;

  bool _isAcquiringLocation = false;
  LocationPoint? _lastAcquiredLocation;
  bool _isAcquiringMapLocation = false;
  String? _mapLocationError;
  LocationFailureType? _mapLocationFailureType;

  DriverNavigationRoute? _navigationRoute;
  bool _isLoadingNavigationRoute = false;
  String? _navigationError;
  int _navigationRequestGeneration = 0;
  String? _navigationLegKey;
  DateTime? _lastNavigationAttemptAt;
  LocationPoint? _lastNavigationOrigin;
  String? _observedRideState;

  DriverEarningsModel? _earnings;
  bool _isLoadingEarnings = false;
  String? _earningsError;

  Timer? _telemetryTimer;
  bool _isSendingTelemetry = false;
  final String? offerSocketBaseUrl;
  final DriverOfferChannelFactory? offerChannelFactory;
  final Future<String?> Function()? offerTokenLoader;
  DriverOfferChannel? _offerSocket;
  String? _offerSocketOwner;
  int _offerSocketGeneration = 0;
  Timer? _offerDebounce;
  bool _offerRefreshRunning = false;
  bool _offerRefreshPending = false;

  DriverProvider({
    required this.driverRepository,
    required this.sessionManager,
    this.offerSocketBaseUrl,
    this.offerChannelFactory,
    this.offerTokenLoader,
    ILocationService? locationService,
    this.arrivalMaxAccuracyMeters =
        LocationConstants.defaultArrivalMaxAccuracyMeters,
    this.arrivalMaxAge = LocationConstants.defaultArrivalMaxAge,
    this.telemetryMaxAccuracyMeters =
        LocationConstants.defaultTelemetryMaxAccuracyMeters,
    this.telemetryMaxAge = LocationConstants.defaultTelemetryMaxAge,
  }) : locationService = locationService ?? const GeolocatorLocationService() {
    sessionManager.addListener(_onSessionChanged);
    _observedRideState = _rideStateFingerprint;
  }

  void _onSessionChanged() {
    _syncOfferSocket();
    final nextRideState = _rideStateFingerprint;
    if (nextRideState != _observedRideState) {
      _observedRideState = nextRideState;
      _invalidateNavigationRoute();
    }
    _syncTelemetryTimer();
    notifyListeners();
  }

  void _syncOfferSocket() {
    if (offerSocketBaseUrl == null) return;
    final owner = sessionManager.isAuthenticated &&
            sessionManager.currentUser?.isDriver == true &&
            sessionManager.isApprovedDriver
        ? sessionManager.currentUser!.id
        : null;
    if (_offerSocketOwner == owner) return;
    final generation = ++_offerSocketGeneration;
    _offerDebounce?.cancel();
    _offerSocket?.dispose();
    _offerSocket = null;
    _offerSocketOwner = owner;
    if (owner == null) {
      _availableOffers = [];
      return;
    }
    unawaited(_connectOfferSocket(owner, generation));
  }

  Future<void> _connectOfferSocket(String owner, int generation) async {
    final token = await (offerTokenLoader?.call() ??
        sessionManager.storageService.getAuthToken());
    if (_isDisposed ||
        generation != _offerSocketGeneration ||
        token == null ||
        token.isEmpty) {
      return;
    }
    final factory = offerChannelFactory ??
        (String url, String token, void Function() connected,
                void Function() offer) =>
            SocketDriverOfferChannel(url, token, connected, offer);
    final socket = factory(offerSocketBaseUrl!, token, () {
      if (!_isDisposed &&
          _offerSocketOwner == owner &&
          generation == _offerSocketGeneration) {
        unawaited(sessionManager.refreshActiveRide());
        _scheduleOfferRefresh();
      }
    }, () {
      if (generation == _offerSocketGeneration) _scheduleOfferRefresh();
    });
    _offerSocket = socket;
    socket.connect();
  }

  void _scheduleOfferRefresh() {
    if (_isDisposed || _offerSocketOwner == null) return;
    _offerDebounce?.cancel();
    _offerDebounce = Timer(const Duration(milliseconds: 250), () async {
      if (_offerRefreshRunning) {
        _offerRefreshPending = true;
        return;
      }
      _offerRefreshRunning = true;
      try {
        do {
          _offerRefreshPending = false;
          if (!_isDisposed && _offerSocketOwner != null) {
            await loadAvailableOffers();
          }
        } while (_offerRefreshPending && !_isDisposed);
      } finally {
        _offerRefreshRunning = false;
      }
    });
  }

  String get _rideStateFingerprint {
    final ride = activeRide;
    if (ride == null || ride.driverId != sessionManager.currentUser?.id) {
      return 'none';
    }
    return '${ride.id}:${ride.status}';
  }

  // Getters
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  bool get isTogglingAvailability => _isTogglingAvailability;
  String? get availabilityError => _availabilityError;

  bool get isLoadingOffers => _isLoadingOffers;
  List<RideModel> get availableOffers => _availableOffers;
  String? get offersError => _offersError;

  bool get isPerformingTripAction => _isPerformingTripAction;
  String? get tripActionError => _tripActionError;
  ArrivalFailureType get arrivalFailureType => _arrivalFailureType;
  double? get arrivalDistanceMeters => _arrivalDistanceMeters;
  double? get arrivalMeasuredAccuracy => _arrivalMeasuredAccuracy;

  bool get isAcquiringLocation => _isAcquiringLocation;
  LocationPoint? get lastAcquiredLocation => _lastAcquiredLocation;
  bool get isAcquiringMapLocation => _isAcquiringMapLocation;
  String? get mapLocationError => _mapLocationError;
  LocationFailureType? get mapLocationFailureType => _mapLocationFailureType;
  DriverNavigationRoute? get navigationRoute => _navigationRoute;
  bool get isLoadingNavigationRoute => _isLoadingNavigationRoute;
  String? get navigationError => _navigationError;

  DriverEarningsModel? get earnings => _earnings;
  bool get isLoadingEarnings => _isLoadingEarnings;
  String? get earningsError => _earningsError;

  DriverProfileModel? get driverProfile => sessionManager.driverProfile;
  RideModel? get activeRide => sessionManager.activeRide;
  bool get isOnline => driverProfile?.isAvailable == true;

  /// Evaluates whether the driver is actively assigned to an ongoing trip.
  /// Uses backend authoritative ride status values (DRIVER_ASSIGNED, DRIVER_ARRIVED, TRIP_IN_PROGRESS).
  bool get hasActiveTrip =>
      activeRide != null &&
      activeRide!.driverId == sessionManager.currentUser?.id &&
      !activeRide!.isTerminal &&
      (activeRide!.isDriverAssigned ||
          activeRide!.isDriverArrived ||
          activeRide!.isInProgress);

  /// Indicates whether periodic telemetry transmission is currently active.
  bool get isTelemetryActive =>
      _telemetryTimer != null && _telemetryTimer!.isActive;

  /// Acquires a fresh, sufficiently accurate driver fix for the map.
  /// The existing telemetry tick supplies the map position when it is already
  /// obtaining a fix, avoiding a second simultaneous GPS request.
  Future<LocationPoint?> refreshMapLocation() async {
    final previous = _lastAcquiredLocation;
    if (isTelemetryActive &&
        previous != null &&
        !previous.isStale(maxAge: telemetryMaxAge)) {
      return previous;
    }
    if (_isAcquiringMapLocation ||
        _isAcquiringLocation ||
        _isSendingTelemetry) {
      return _lastAcquiredLocation;
    }

    _isAcquiringMapLocation = true;
    _mapLocationError = null;
    _mapLocationFailureType = null;
    notifyListeners();
    try {
      final point = await locationService.getCurrentLocation(
        timeout: const Duration(seconds: 8),
        maxAllowedAccuracyMeters: telemetryMaxAccuracyMeters,
        maxAge: telemetryMaxAge,
      );
      final timestamp = point.timestamp.toUtc();
      final age = DateTime.now().toUtc().difference(timestamp);
      if (!point.isValidCoordinates ||
          (point.latitude == 0 && point.longitude == 0) ||
          !point.accuracy.isFinite ||
          point.accuracy < 0 ||
          point.accuracy > telemetryMaxAccuracyMeters ||
          age > telemetryMaxAge ||
          age < const Duration(seconds: -5)) {
        throw const LocationException(
          failureType: LocationFailureType.accuracyTooLow,
          message: 'The latest GPS fix is invalid, inaccurate, or stale.',
        );
      }
      _lastAcquiredLocation = point;
      _mapLocationError = null;
      _mapLocationFailureType = null;
      notifyListeners();
      return point;
    } on LocationException catch (e) {
      _mapLocationError = e.message;
      _mapLocationFailureType = e.failureType;
      notifyListeners();
      return null;
    } catch (_) {
      _mapLocationError =
          'Unable to get a current GPS fix. Check location access and try again.';
      _mapLocationFailureType = LocationFailureType.unknown;
      notifyListeners();
      return null;
    } finally {
      _isAcquiringMapLocation = false;
      notifyListeners();
    }
  }

  /// Refreshes the active road leg when the ride changes, the driver moves at
  /// least 100 metres, or one minute has elapsed since the previous request.
  Future<void> refreshNavigationRoute({bool force = false}) async {
    final ride = activeRide;
    final leg = ride == null
        ? null
        : ride.isDriverAssigned
            ? 'pickup'
            : ride.isInProgress
                ? 'destination'
                : null;
    if (!hasActiveTrip || leg == null) {
      _invalidateNavigationRoute();
      notifyListeners();
      return;
    }

    final legKey = '${ride!.id}:$leg';
    if (_navigationLegKey != legKey) {
      _invalidateNavigationRoute();
      _navigationLegKey = legKey;
      force = true;
    }
    if (_isLoadingNavigationRoute) return;

    final origin = _lastAcquiredLocation;
    if (origin == null ||
        !origin.isValidCoordinates ||
        origin.isStale(maxAge: telemetryMaxAge) ||
        origin.accuracy > telemetryMaxAccuracyMeters) {
      return;
    }

    final now = DateTime.now().toUtc();
    final movedMeters = _lastNavigationOrigin == null
        ? double.infinity
        : _distanceMeters(_lastNavigationOrigin!, origin);
    final elapsed = _lastNavigationAttemptAt == null
        ? const Duration(days: 1)
        : now.difference(_lastNavigationAttemptAt!);
    if (!force && movedMeters < 100 && elapsed < const Duration(minutes: 1)) {
      return;
    }

    final generation = ++_navigationRequestGeneration;
    final requestedRideId = ride.id;
    final requestedStatus = ride.status;
    _lastNavigationOrigin = origin;
    _lastNavigationAttemptAt = now;
    _navigationError = null;
    _isLoadingNavigationRoute = true;
    notifyListeners();

    try {
      final route = await driverRepository.getNavigationRoute(
        rideId: requestedRideId,
        latitude: origin.latitude,
        longitude: origin.longitude,
      );
      if (!_isCurrentNavigationRequest(
        generation,
        requestedRideId,
        requestedStatus,
      )) {
        return;
      }
      if (route.rideId.isNotEmpty && route.rideId != requestedRideId) {
        throw const FormatException('Road route belongs to another ride.');
      }
      if (route.target != leg) {
        throw const FormatException(
            'Road route target no longer matches this trip.');
      }
      _navigationRoute = route;
      _navigationError = null;
    } on FormatException catch (e) {
      if (_isCurrentNavigationRequest(
        generation,
        requestedRideId,
        requestedStatus,
      )) {
        _navigationRoute = null;
        _navigationError = e.message;
      }
    } on ApiException catch (e) {
      if (_isCurrentNavigationRequest(
        generation,
        requestedRideId,
        requestedStatus,
      )) {
        _navigationRoute = null;
        _navigationError = e.message;
      }
    } catch (_) {
      if (_isCurrentNavigationRequest(
        generation,
        requestedRideId,
        requestedStatus,
      )) {
        _navigationRoute = null;
        _navigationError =
            'Road navigation is unavailable. Trip locations are still shown.';
      }
    } finally {
      if (generation == _navigationRequestGeneration) {
        _isLoadingNavigationRoute = false;
        notifyListeners();
      }
    }
  }

  bool _isCurrentNavigationRequest(
    int generation,
    String rideId,
    String status,
  ) {
    final ride = activeRide;
    return !_isDisposed &&
        generation == _navigationRequestGeneration &&
        hasActiveTrip &&
        ride?.id == rideId &&
        ride?.status == status;
  }

  void _invalidateNavigationRoute() {
    _navigationRequestGeneration++;
    _navigationRoute = null;
    _isLoadingNavigationRoute = false;
    _navigationError = null;
    _navigationLegKey = null;
    _lastNavigationAttemptAt = null;
    _lastNavigationOrigin = null;
  }

  double _distanceMeters(LocationPoint from, LocationPoint to) {
    const earthRadius = 6371000.0;
    final lat1 = from.latitude * math.pi / 180;
    final lat2 = to.latitude * math.pi / 180;
    final deltaLat = (to.latitude - from.latitude) * math.pi / 180;
    final deltaLon = (to.longitude - from.longitude) * math.pi / 180;
    final a = math.sin(deltaLat / 2) * math.sin(deltaLat / 2) +
        math.cos(lat1) *
            math.cos(lat2) *
            math.sin(deltaLon / 2) *
            math.sin(deltaLon / 2);
    return earthRadius * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  /// Load driver gross recorded fares summary.
  Future<void> loadEarnings() async {
    _isLoadingEarnings = true;
    _earningsError = null;
    notifyListeners();

    try {
      _earnings = await driverRepository.getEarnings();
    } on ApiException catch (e) {
      _earningsError = e.message;
    } catch (e) {
      _earningsError = 'Unable to load gross recorded fares: $e';
    } finally {
      _isLoadingEarnings = false;
      notifyListeners();
    }
  }

  /// Refresh driver profile, active ride recovery, and dispatch queue.
  Future<void> loadDriverState({bool silent = false}) async {
    if (!silent) {
      _isLoading = true;
      _errorMessage = null;
      notifyListeners();
    }

    try {
      final profile = await driverRepository.getDriverProfile();
      sessionManager.setDriverProfile(profile);

      await sessionManager.refreshActiveRide();
      await loadEarnings();

      if (profile.isAvailable && !hasActiveTrip) {
        await loadAvailableOffers();
      } else {
        _availableOffers = [];
      }
    } on ApiException catch (e) {
      _errorMessage = e.message;
    } catch (_) {
      _errorMessage = 'Unable to refresh driver operational status.';
    } finally {
      _isLoading = false;
      _syncTelemetryTimer();
      notifyListeners();
    }
  }

  /// Toggle online / offline shift availability state with backend verification.
  Future<bool> toggleAvailability(bool targetState) async {
    if (_isTogglingAvailability) return false;

    // Guard: Prevent going offline while on an active assigned trip
    if (!targetState && hasActiveTrip) {
      _availabilityError =
          'Cannot go offline while assigned to an active trip in progress.';
      notifyListeners();
      return false;
    }

    _isTogglingAvailability = true;
    _availabilityError = null;
    notifyListeners();

    try {
      final updatedState = await driverRepository.setAvailability(targetState);

      if (driverProfile != null) {
        final updatedProfile =
            driverProfile!.copyWith(isAvailable: updatedState);
        sessionManager.setDriverProfile(updatedProfile);
      }

      if (updatedState && !hasActiveTrip) {
        await loadAvailableOffers();
      } else {
        _availableOffers = [];
      }

      _isTogglingAvailability = false;
      _syncTelemetryTimer();
      notifyListeners();
      return true;
    } on ConflictException catch (e) {
      _isTogglingAvailability = false;
      if (e.code == 'CANNOT_GO_OFFLINE_WITH_ACTIVE_RIDE') {
        _availabilityError =
            'Cannot go offline while assigned to an active trip.';
      } else {
        _availabilityError = e.message;
      }
      notifyListeners();
      return false;
    } on ForbiddenException catch (e) {
      _isTogglingAvailability = false;
      if (e.code == 'DRIVER_SUSPENDED') {
        _availabilityError =
            'Account suspended. Contact ABU-authorised administration.';
      } else if (e.code == 'DRIVER_NOT_APPROVED') {
        _availabilityError =
            'Driver account is pending administrative accreditation.';
      } else {
        _availabilityError = e.message;
      }
      notifyListeners();
      return false;
    } on ApiException catch (e) {
      _isTogglingAvailability = false;
      _availabilityError = e.message;
      notifyListeners();
      return false;
    } catch (_) {
      _isTogglingAvailability = false;
      _availabilityError =
          'Failed to update availability. Check network connection.';
      notifyListeners();
      return false;
    }
  }

  /// Fetch requesting rides matching driver vehicle category and campus zones.
  Future<void> loadAvailableOffers() async {
    if (!isOnline || hasActiveTrip) {
      _availableOffers = [];
      notifyListeners();
      return;
    }

    _isLoadingOffers = true;
    _offersError = null;
    final owner = sessionManager.currentUser?.id;
    notifyListeners();

    try {
      final offers = await driverRepository.getAvailableOffers();
      if (_isDisposed || owner != sessionManager.currentUser?.id) return;
      _availableOffers = offers;
    } on ApiException catch (e) {
      _offersError = e.message;
    } catch (_) {
      _offersError = 'Failed to load dispatch offers.';
    } finally {
      _isLoadingOffers = false;
      if (!_isDisposed) notifyListeners();
    }
  }

  /// Accept an available dispatch ride offer.
  Future<RideModel?> acceptRide(String rideId) async {
    if (_isPerformingTripAction) return null;

    _isPerformingTripAction = true;
    _tripActionError = null;
    notifyListeners();

    try {
      final ride = await driverRepository.acceptRide(rideId);
      await sessionManager.refreshActiveRide();
      _availableOffers.removeWhere((o) => o.id == rideId);

      _isPerformingTripAction = false;
      _syncTelemetryTimer();
      notifyListeners();
      return ride;
    } on ConflictException catch (e) {
      _isPerformingTripAction = false;
      if (e.code == 'RIDE_NOT_AVAILABLE') {
        _tripActionError =
            'This ride has already been accepted by another driver.';
        _availableOffers.removeWhere((o) => o.id == rideId);
      } else if (e.code == 'DRIVER_ALREADY_BUSY') {
        _tripActionError =
            'You are already assigned to an active trip in progress.';
      } else if (e.code == 'DRIVER_UNAVAILABLE') {
        _tripActionError =
            'You must be online and available to accept ride offers.';
      } else {
        _tripActionError = e.message;
      }
      notifyListeners();
      return null;
    } on ForbiddenException catch (e) {
      _isPerformingTripAction = false;
      if (e.code == 'SELF_ACCEPTANCE_FORBIDDEN') {
        _tripActionError = 'Drivers cannot accept their own ride requests.';
      } else {
        _tripActionError = e.message;
      }
      notifyListeners();
      return null;
    } on ApiException catch (e) {
      _isPerformingTripAction = false;
      _tripActionError = e.message;
      notifyListeners();
      return null;
    } catch (_) {
      _isPerformingTripAction = false;
      _tripActionError = 'Failed to accept ride. Please try again.';
      notifyListeners();
      return null;
    }
  }

  /// Report driver arrival at passenger pickup landmark using actual device GPS location.
  ///
  /// CRITICAL SECURITY RULE:
  /// Never substitute pickup coordinates, destination coordinates, or default values.
  /// If device location cannot be acquired, arrival reporting fails closed.
  Future<bool> reportArrival(String rideId) async {
    if (_isPerformingTripAction) return false;

    _isPerformingTripAction = true;
    _isAcquiringLocation = true;
    _tripActionError = null;
    _arrivalFailureType = ArrivalFailureType.none;
    _arrivalDistanceMeters = null;
    _arrivalMeasuredAccuracy = null;
    notifyListeners();

    // 1. Acquire actual device GPS coordinates via native location service
    LocationPoint location;
    try {
      location = await locationService.getCurrentLocation(
        timeout: const Duration(seconds: 12),
        maxAllowedAccuracyMeters: arrivalMaxAccuracyMeters,
        maxAge: arrivalMaxAge,
      );
      _lastAcquiredLocation = location;
    } on LocationException catch (e) {
      _isAcquiringLocation = false;
      _isPerformingTripAction = false;
      if (e.failureType == LocationFailureType.serviceDisabled) {
        _arrivalFailureType = ArrivalFailureType.servicesDisabled;
        _tripActionError =
            'Location services (GPS) are turned off. Please turn on Location in system settings.';
      } else if (e.failureType == LocationFailureType.permissionDenied) {
        _arrivalFailureType = ArrivalFailureType.permissionDenied;
        _tripActionError =
            'Location permission is required to verify arrival at pickup.';
      } else if (e.failureType == LocationFailureType.permissionDeniedForever) {
        _arrivalFailureType = ArrivalFailureType.permissionDenied;
        _tripActionError =
            'Location permission is permanently denied. Please grant location access in App Settings.';
      } else if (e.failureType == LocationFailureType.accuracyTooLow) {
        _arrivalFailureType = ArrivalFailureType.accuracyTooLow;
        _arrivalMeasuredAccuracy = e.measuredAccuracy;
        final accStr = e.measuredAccuracy != null
            ? ' (±${e.measuredAccuracy!.toStringAsFixed(0)}m, required ≤25m)'
            : '';
        _tripActionError =
            'GPS accuracy is too low$accStr. Please move to an open area with a clearer view of the sky and try again.';
      } else if (e.failureType == LocationFailureType.staleLocation) {
        _arrivalFailureType = ArrivalFailureType.staleLocation;
        _tripActionError = e.message;
      } else if (e.failureType == LocationFailureType.timeout) {
        _arrivalFailureType = ArrivalFailureType.timeout;
        _tripActionError =
            'Location acquisition timed out. Please check your GPS signal and try again.';
      } else {
        _arrivalFailureType = ArrivalFailureType.other;
        _tripActionError = e.message;
      }
      notifyListeners();
      return false;
    } catch (_) {
      _isAcquiringLocation = false;
      _isPerformingTripAction = false;
      _arrivalFailureType = ArrivalFailureType.servicesDisabled;
      _tripActionError =
          'Location services (GPS) are turned off. Please turn on Location in system settings.';
      notifyListeners();
      return false;
    }

    _isAcquiringLocation = false;
    notifyListeners();

    // 2. Submit actual device coordinates to backend for authoritative geofence verification
    try {
      await driverRepository.reportArrival(
        rideId,
        latitude: location.latitude,
        longitude: location.longitude,
        timestamp: location.timestamp,
      );
      await sessionManager.refreshActiveRide();

      _isPerformingTripAction = false;
      _arrivalFailureType = ArrivalFailureType.none;
      _syncTelemetryTimer();
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _isPerformingTripAction = false;
      if (e.code == 'ARRIVAL_GEOFENCE_NOT_MET') {
        _arrivalFailureType = ArrivalFailureType.geofenceNotMet;
        double? dist;
        if (e.details is Map) {
          final rawDist = e.details['calculated_distance_meters'];
          if (rawDist is num) dist = rawDist.toDouble();
        }
        _arrivalDistanceMeters = dist;
        _tripActionError =
            'You are outside the 100-metre arrival radius. Please move closer to the pickup landmark.';
      } else if (e.code == 'STALE_LOCATION_DATA') {
        _arrivalFailureType = ArrivalFailureType.staleLocation;
        _tripActionError =
            'Location reading is stale. Please wait for an updated GPS fix.';
      } else if (e.code == 'MISSING_LOCATION_DATA') {
        _arrivalFailureType = ArrivalFailureType.other;
        _tripActionError =
            'Driver location coordinates are required for arrival verification.';
      } else {
        _arrivalFailureType = ArrivalFailureType.other;
        _tripActionError = e.message;
      }
      notifyListeners();
      return false;
    } catch (_) {
      _isPerformingTripAction = false;
      _arrivalFailureType = ArrivalFailureType.other;
      _tripActionError =
          'Failed to verify arrival with server. Please check your network connection.';
      notifyListeners();
      return false;
    }
  }

  /// Development-only simulated arrival at pickup coordinates.
  /// Gated by [kDebugMode] — in release builds this is a no-op that returns false.
  /// Sets simulated location on [DevSimulationLocationService], invokes standard
  /// [reportArrival] which submits coordinates to backend geofence verification,
  /// and clears simulation state in the finally block.
  Future<bool> reportArrivalSimulated(
    String rideId,
    double lat,
    double lon,
  ) async {
    if (!kDebugMode) return false;
    final locSvc = locationService;
    if (locSvc is DevSimulationLocationService) {
      locSvc.setSimulatedLocation(lat, lon);
    }
    try {
      return await reportArrival(rideId);
    } finally {
      if (locSvc is DevSimulationLocationService) {
        locSvc.clearSimulatedLocation();
      }
    }
  }

  /// Start trip once passenger is on board.
  Future<bool> startTrip(String rideId) async {
    if (_isPerformingTripAction) return false;

    _isPerformingTripAction = true;
    _tripActionError = null;
    notifyListeners();

    try {
      await driverRepository.startTrip(rideId);
      await sessionManager.refreshActiveRide();

      _isPerformingTripAction = false;
      _syncTelemetryTimer();
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _isPerformingTripAction = false;
      _tripActionError = e.message;
      notifyListeners();
      return false;
    } catch (_) {
      _isPerformingTripAction = false;
      _tripActionError = 'Failed to start trip. Please try again.';
      notifyListeners();
      return false;
    }
  }

  /// Complete trip at destination.
  Future<bool> completeTrip(String rideId) async {
    if (_isPerformingTripAction) return false;

    _isPerformingTripAction = true;
    _tripActionError = null;
    notifyListeners();

    try {
      await driverRepository.completeTrip(rideId);
      await sessionManager.refreshActiveRide();
      await loadDriverState(silent: true);

      _isPerformingTripAction = false;
      _syncTelemetryTimer();
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _isPerformingTripAction = false;
      _tripActionError = e.message;
      notifyListeners();
      return false;
    } catch (_) {
      _isPerformingTripAction = false;
      _tripActionError = 'Failed to complete trip. Please try again.';
      notifyListeners();
      return false;
    }
  }

  /// Cancel trip with reason.
  Future<bool> cancelTrip(String rideId, {String? reason}) async {
    if (_isPerformingTripAction) return false;

    _isPerformingTripAction = true;
    _tripActionError = null;
    notifyListeners();

    try {
      await driverRepository.cancelTrip(rideId, reason: reason);
      await sessionManager.refreshActiveRide();
      await loadDriverState(silent: true);

      _isPerformingTripAction = false;
      _syncTelemetryTimer();
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _isPerformingTripAction = false;
      _tripActionError = e.message;
      notifyListeners();
      return false;
    } catch (_) {
      _isPerformingTripAction = false;
      _tripActionError = 'Failed to cancel trip. Please try again.';
      notifyListeners();
      return false;
    }
  }

  /// Periodic telemetry management:
  /// Only runs when the driver is online, authenticated, and actively assigned to an ongoing ride.
  void _syncTelemetryTimer() {
    final isEligible =
        isOnline && hasActiveTrip && sessionManager.isAuthenticated;
    if (isEligible) {
      if (_telemetryTimer == null || !_telemetryTimer!.isActive) {
        _telemetryTimer = Timer.periodic(
          const Duration(seconds: 15),
          (_) => _sendTelemetryTick(),
        );
        _sendTelemetryTick();
      }
    } else {
      _telemetryTimer?.cancel();
      _telemetryTimer = null;
    }
  }

  /// Ingests a single GPS reading for the active ride telemetry pipeline.
  /// Prevents overlapping concurrent location requests and network calls.
  Future<void> _sendTelemetryTick() async {
    if (!isOnline || !hasActiveTrip || !sessionManager.isAuthenticated) {
      _telemetryTimer?.cancel();
      _telemetryTimer = null;
      return;
    }

    if (_isSendingTelemetry) return;
    _isSendingTelemetry = true;

    try {
      final point = await locationService.getCurrentLocation(
        timeout: const Duration(seconds: 6),
        maxAllowedAccuracyMeters: telemetryMaxAccuracyMeters,
        maxAge: telemetryMaxAge,
      );
      _lastAcquiredLocation = point;
      notifyListeners();

      await driverRepository.updateDriverLocation(
        latitude: point.latitude,
        longitude: point.longitude,
        heading: point.heading,
        speed: point.speed,
        timestamp: point.timestamp,
      );
    } catch (_) {
      // Telemetry ticks fail silently without disrupting user operations
    } finally {
      _isSendingTelemetry = false;
    }
  }

  @visibleForTesting
  Future<void> sendTelemetryTickForTesting() => _sendTelemetryTick();

  /// Open platform location settings (when GPS is turned off).
  Future<bool> openLocationSettings() => locationService.openLocationSettings();

  /// Open platform app settings (when permissions are permanently denied).
  Future<bool> openAppSettings() => locationService.openAppSettings();

  void clearAvailabilityError() {
    _availabilityError = null;
    notifyListeners();
  }

  void clearTripActionError() {
    _tripActionError = null;
    _arrivalFailureType = ArrivalFailureType.none;
    _arrivalDistanceMeters = null;
    _arrivalMeasuredAccuracy = null;
    notifyListeners();
  }

  void clearErrorMessage() {
    _errorMessage = null;
    notifyListeners();
  }

  /// Stops periodic telemetry updates immediately.
  void stopTelemetry() {
    _telemetryTimer?.cancel();
    _telemetryTimer = null;
  }

  bool _isDisposed = false;

  @override
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _offerSocketGeneration++;
    _offerDebounce?.cancel();
    _offerSocket?.dispose();
    sessionManager.removeListener(_onSessionChanged);
    _telemetryTimer?.cancel();
    _telemetryTimer = null;
    super.dispose();
  }
}
