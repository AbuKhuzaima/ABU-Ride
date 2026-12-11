import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

/// Permission status enumeration mapped from platform-specific values.
enum LocationPermissionStatus {
  granted,
  denied,
  deniedForever,
  serviceDisabled,
}

/// Enumeration of distinct location acquisition failure reasons.
enum LocationFailureType {
  serviceDisabled,
  permissionDenied,
  permissionDeniedForever,
  timeout,
  accuracyTooLow,
  staleLocation,
  invalidCoordinates,
  unknown,
}

/// System-wide location, freshness, and accuracy threshold constants for ABU Ride.
class LocationConstants {
  /// Tightened arrival GPS accuracy threshold (25.0 metres).
  ///
  /// Selected to provide a strict 4:1 safety margin against the backend's 100m geofence radius.
  /// This guarantees that driver coordinate inaccuracy cannot falsely satisfy arrival verification
  /// while the driver remains outside the physical landmark perimeter.
  static const double defaultArrivalMaxAccuracyMeters = 25.0;

  /// Arrival freshness threshold: requires a recent reading within 25 seconds.
  ///
  /// Rejects stale cached fixes and ensures the driver is currently at the pickup landmark.
  static const Duration defaultArrivalMaxAge = Duration(seconds: 25);

  /// Telemetry accuracy tolerance (100.0 metres).
  ///
  /// Allows continuous breadcrumb tracking even under partial satellite obscuration.
  static const double defaultTelemetryMaxAccuracyMeters = 100.0;

  /// Telemetry freshness tolerance: aligned with backend MAX_TELEMETRY_AGE_SECONDS (120 seconds).
  static const Duration defaultTelemetryMaxAge = Duration(seconds: 120);

  /// Default GPS hardware acquisition timeout (10 seconds).
  static const Duration defaultLocationTimeout = Duration(seconds: 10);
}

/// Normalized device location reading with timestamp and accuracy metadata.
@immutable
class LocationPoint {
  final double latitude;
  final double longitude;
  final double accuracy; // meters
  final DateTime timestamp;
  final double? heading;
  final double? speed;

  const LocationPoint({
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    required this.timestamp,
    this.heading,
    this.speed,
  });

  /// Validates standard WGS84 coordinate bounds.
  bool get isValidCoordinates {
    return latitude >= -90.0 &&
        latitude <= 90.0 &&
        longitude >= -180.0 &&
        longitude <= 180.0 &&
        !latitude.isNaN &&
        !longitude.isNaN;
  }

  /// Evaluates whether the location fix is older than the permitted threshold.
  bool isStale({Duration maxAge = LocationConstants.defaultTelemetryMaxAge}) {
    final now = DateTime.now().toUtc();
    final readingTime = timestamp.toUtc();
    return now.difference(readingTime) > maxAge;
  }

  Map<String, dynamic> toJson() {
    return {
      'latitude': latitude,
      'longitude': longitude,
      'accuracy': accuracy,
      'timestamp': timestamp.toIso8601String(),
      if (heading != null) 'heading': heading,
      if (speed != null) 'speed': speed,
    };
  }

  @override
  String toString() =>
      'LocationPoint(lat: $latitude, lon: $longitude, acc: ${accuracy}m, time: ${timestamp.toIso8601String()})';
}

/// Structured exception thrown when location acquisition or validation fails.
class LocationException implements Exception {
  final LocationFailureType failureType;
  final String message;
  final double? measuredAccuracy;

  const LocationException({
    required this.failureType,
    required this.message,
    this.measuredAccuracy,
  });

  @override
  String toString() => 'LocationException($failureType): $message';
}

/// Abstract contract for device location services enabling comprehensive unit and widget testing.
abstract class ILocationService {
  /// Check current location permission status without prompting.
  Future<LocationPermissionStatus> checkPermission();

  /// Prompt the user for runtime location permission.
  Future<LocationPermissionStatus> requestPermission();

  /// Check whether GPS/location hardware is enabled on the device.
  Future<bool> isLocationServiceEnabled();

  /// Acquire the device's actual current location with freshness and accuracy validation.
  /// Throws [LocationException] if services are disabled, permissions denied, timeout occurs,
  /// or accuracy / freshness criteria are not met.
  Future<LocationPoint> getCurrentLocation({
    Duration timeout = LocationConstants.defaultLocationTimeout,
    double maxAllowedAccuracyMeters =
        LocationConstants.defaultArrivalMaxAccuracyMeters,
    Duration maxAge = LocationConstants.defaultArrivalMaxAge,
  });

  /// Open platform location settings (when GPS is turned off).
  Future<bool> openLocationSettings();

  /// Open platform application settings (when permissions are permanently denied).
  Future<bool> openAppSettings();
}

/// Production implementation backed by the Flutter `geolocator` package.
class GeolocatorLocationService implements ILocationService {
  const GeolocatorLocationService();

  @override
  Future<bool> isLocationServiceEnabled() async {
    try {
      return await Geolocator.isLocationServiceEnabled();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<LocationPermissionStatus> checkPermission() async {
    final serviceEnabled = await isLocationServiceEnabled();
    if (!serviceEnabled) {
      return LocationPermissionStatus.serviceDisabled;
    }

    final permission = await Geolocator.checkPermission();
    return _mapPermission(permission);
  }

  @override
  Future<LocationPermissionStatus> requestPermission() async {
    final serviceEnabled = await isLocationServiceEnabled();
    if (!serviceEnabled) {
      return LocationPermissionStatus.serviceDisabled;
    }

    final permission = await Geolocator.requestPermission();
    return _mapPermission(permission);
  }

  @override
  Future<LocationPoint> getCurrentLocation({
    Duration timeout = LocationConstants.defaultLocationTimeout,
    double maxAllowedAccuracyMeters =
        LocationConstants.defaultArrivalMaxAccuracyMeters,
    Duration maxAge = LocationConstants.defaultArrivalMaxAge,
  }) async {
    // 1. Verify location hardware is enabled
    final serviceEnabled = await isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw const LocationException(
        failureType: LocationFailureType.serviceDisabled,
        message:
            'Location services (GPS) are turned off. Please enable GPS in device settings.',
      );
    }

    // 2. Check and request permission if needed
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        throw const LocationException(
          failureType: LocationFailureType.permissionDenied,
          message:
              'Location permission is required to verify arrival at pickup.',
        );
      }
    }

    if (permission == LocationPermission.deniedForever) {
      throw const LocationException(
        failureType: LocationFailureType.permissionDeniedForever,
        message:
            'Location permission is permanently denied. Please grant location access in App Settings.',
      );
    }

    // 3. Acquire current device position
    Position position;
    try {
      position = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: timeout,
        ),
      );
    } on TimeoutException {
      throw const LocationException(
        failureType: LocationFailureType.timeout,
        message:
            'Location acquisition timed out. Please check your GPS signal and try again.',
      );
    } catch (e) {
      throw LocationException(
        failureType: LocationFailureType.unknown,
        message: 'Unable to acquire location reading: ${e.toString()}',
      );
    }

    // 4. Wrap reading
    final point = LocationPoint(
      latitude: position.latitude,
      longitude: position.longitude,
      accuracy: position.accuracy,
      timestamp: position.timestamp,
      heading: position.heading,
      speed: position.speed,
    );

    // 5. Validate coordinate sanity
    if (!point.isValidCoordinates) {
      throw const LocationException(
        failureType: LocationFailureType.invalidCoordinates,
        message: 'Device reported invalid GPS coordinates.',
      );
    }

    // 6. Validate accuracy threshold
    if (point.accuracy > maxAllowedAccuracyMeters) {
      throw LocationException(
        failureType: LocationFailureType.accuracyTooLow,
        message:
            'GPS accuracy is too low (±${point.accuracy.toStringAsFixed(0)}m, required ≤${maxAllowedAccuracyMeters.toStringAsFixed(0)}m). Please move to an open area with a clearer view of the sky and try again.',
        measuredAccuracy: point.accuracy,
      );
    }

    // 7. Validate freshness
    if (point.isStale(maxAge: maxAge)) {
      final ageSec =
          DateTime.now().toUtc().difference(point.timestamp.toUtc()).inSeconds;
      throw LocationException(
        failureType: LocationFailureType.staleLocation,
        message:
            'Location reading is stale (${ageSec}s old, maximum allowed ${maxAge.inSeconds}s). Please wait for an updated GPS fix.',
      );
    }

    return point;
  }

  @override
  Future<bool> openLocationSettings() async {
    try {
      return await Geolocator.openLocationSettings();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openAppSettings() async {
    try {
      return await Geolocator.openAppSettings();
    } catch (_) {
      return false;
    }
  }

  LocationPermissionStatus _mapPermission(LocationPermission permission) {
    switch (permission) {
      case LocationPermission.always:
      case LocationPermission.whileInUse:
        return LocationPermissionStatus.granted;
      case LocationPermission.denied:
        return LocationPermissionStatus.denied;
      case LocationPermission.deniedForever:
        return LocationPermissionStatus.deniedForever;
      case LocationPermission.unableToDetermine:
        return LocationPermissionStatus.denied;
    }
  }
}

/// Development-only simulation location service that decorates an underlying [ILocationService].
/// In debug mode ([kDebugMode]), it allows simulating location at specific coordinates (e.g. pickup point).
/// In release mode or when simulation is inactive, it delegates directly to the underlying hardware implementation.
class DevSimulationLocationService implements ILocationService {
  final ILocationService delegate;
  LocationPoint? _simulatedLocation;
  bool _isSimulationActive = false;

  DevSimulationLocationService({required this.delegate});

  /// Whether simulated location is currently active and permitted (debug builds only).
  bool get isSimulationActive => kDebugMode && _isSimulationActive;

  /// The currently configured simulated coordinate point, or null if inactive.
  LocationPoint? get simulatedLocation =>
      kDebugMode ? _simulatedLocation : null;

  /// Sets the simulated coordinate location for development testing.
  /// No-op in release mode.
  void setSimulatedLocation(
    double latitude,
    double longitude, {
    double accuracy = 8.0,
  }) {
    if (!kDebugMode) return;
    _simulatedLocation = LocationPoint(
      latitude: latitude,
      longitude: longitude,
      accuracy: accuracy,
      timestamp: DateTime.now().toUtc(),
    );
    _isSimulationActive = true;
  }

  /// Clears the simulated location and reverts to hardware GPS readings.
  void clearSimulatedLocation() {
    _simulatedLocation = null;
    _isSimulationActive = false;
  }

  @override
  Future<bool> isLocationServiceEnabled() async {
    if (kDebugMode && _isSimulationActive) return true;
    return delegate.isLocationServiceEnabled();
  }

  @override
  Future<LocationPermissionStatus> checkPermission() async {
    if (kDebugMode && _isSimulationActive) {
      return LocationPermissionStatus.granted;
    }
    return delegate.checkPermission();
  }

  @override
  Future<LocationPermissionStatus> requestPermission() async {
    if (kDebugMode && _isSimulationActive) {
      return LocationPermissionStatus.granted;
    }
    return delegate.requestPermission();
  }

  @override
  Future<LocationPoint> getCurrentLocation({
    Duration timeout = LocationConstants.defaultLocationTimeout,
    double maxAllowedAccuracyMeters =
        LocationConstants.defaultArrivalMaxAccuracyMeters,
    Duration maxAge = LocationConstants.defaultArrivalMaxAge,
  }) async {
    if (kDebugMode && _isSimulationActive && _simulatedLocation != null) {
      // Yield fresh reading at simulated coordinates with current UTC timestamp
      return LocationPoint(
        latitude: _simulatedLocation!.latitude,
        longitude: _simulatedLocation!.longitude,
        accuracy: _simulatedLocation!.accuracy,
        timestamp: DateTime.now().toUtc(),
      );
    }
    return delegate.getCurrentLocation(
      timeout: timeout,
      maxAllowedAccuracyMeters: maxAllowedAccuracyMeters,
      maxAge: maxAge,
    );
  }

  @override
  Future<bool> openLocationSettings() => delegate.openLocationSettings();

  @override
  Future<bool> openAppSettings() => delegate.openAppSettings();
}
