import 'package:flutter/foundation.dart';

/// Connection and freshness status of the driver's real-time telemetry.
enum TrackingStatus {
  /// Initial state: ride is active but no driver GPS coordinates have arrived yet.
  unavailable,

  /// Live: recent valid driver coordinates arrived within the last 30 seconds.
  live,

  /// Delayed: updates have stopped arriving within expected interval (30s - 60s ago).
  delayed,

  /// Stale: last update is older than 60 seconds. Marker must indicate outdated fix.
  stale,

  /// Disconnected: real-time WebSocket connection is unavailable or dropped.
  disconnected,
}

/// Normalized real-time location telemetry packet emitted by the driver.
@immutable
class DriverLocationUpdate {
  final String rideId;
  final double latitude;
  final double longitude;
  final double? heading;
  final DateTime timestamp;

  const DriverLocationUpdate({
    required this.rideId,
    required this.latitude,
    required this.longitude,
    this.heading,
    required this.timestamp,
  });

  /// Validates standard geographic coordinate limits (rejects (0,0) and NaNs).
  bool get isValidCoordinates {
    return latitude >= -90.0 &&
        latitude <= 90.0 &&
        longitude >= -180.0 &&
        longitude <= 180.0 &&
        !latitude.isNaN &&
        !longitude.isNaN &&
        (latitude != 0.0 || longitude != 0.0);
  }

  /// Calculates reading age in seconds against a target UTC timestamp.
  int ageSeconds(DateTime now) {
    return now.toUtc().difference(timestamp.toUtc()).inSeconds;
  }

  factory DriverLocationUpdate.fromJson(Map<String, dynamic> json) {
    final lat = (json['latitude'] as num?)?.toDouble() ?? 0.0;
    final lon = (json['longitude'] as num?)?.toDouble() ?? 0.0;
    final heading = (json['heading'] as num?)?.toDouble();

    DateTime ts;
    final rawTs = json['timestamp'];
    if (rawTs is String) {
      ts = DateTime.tryParse(rawTs)?.toUtc() ?? DateTime.now().toUtc();
    } else {
      ts = DateTime.now().toUtc();
    }

    return DriverLocationUpdate(
      rideId: json['ride_id']?.toString() ?? '',
      latitude: lat,
      longitude: lon,
      heading: heading,
      timestamp: ts,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DriverLocationUpdate &&
          runtimeType == other.runtimeType &&
          rideId == other.rideId &&
          latitude == other.latitude &&
          longitude == other.longitude &&
          heading == other.heading &&
          timestamp == other.timestamp;

  @override
  int get hashCode =>
      rideId.hashCode ^
      latitude.hashCode ^
      longitude.hashCode ^
      heading.hashCode ^
      timestamp.hashCode;

  @override
  String toString() =>
      'DriverLocationUpdate(rideId: $rideId, lat: $latitude, lon: $longitude, heading: $heading, ts: ${timestamp.toIso8601String()})';
}
