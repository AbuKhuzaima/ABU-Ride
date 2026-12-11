import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

@immutable
class DriverNavigationRoute {
  final String rideId;
  final String target;
  final String targetName;
  final int distanceMeters;
  final int durationSeconds;
  final List<LatLng> points;

  const DriverNavigationRoute({
    required this.rideId,
    required this.target,
    required this.targetName,
    required this.distanceMeters,
    required this.durationSeconds,
    required this.points,
  });

  factory DriverNavigationRoute.fromJson(Map<String, dynamic> json) {
    if (json['road_navigation_available'] != true) {
      throw FormatException(
        json['message'] as String? ?? 'Road navigation is unavailable.',
      );
    }

    final geometry = json['geometry'];
    final coordinates =
        geometry is Map<String, dynamic> ? geometry['coordinates'] : null;
    if (geometry is! Map<String, dynamic> ||
        geometry['type'] != 'LineString' ||
        coordinates is! List ||
        coordinates.length < 2) {
      throw const FormatException('Road route geometry is unavailable.');
    }

    final points = <LatLng>[];
    for (final coordinate in coordinates) {
      if (coordinate is! List || coordinate.length < 2) {
        throw const FormatException('Road route geometry is malformed.');
      }
      final longitude = (coordinate[0] as num?)?.toDouble();
      final latitude = (coordinate[1] as num?)?.toDouble();
      if (latitude == null ||
          longitude == null ||
          !latitude.isFinite ||
          !longitude.isFinite ||
          latitude < -90 ||
          latitude > 90 ||
          longitude < -180 ||
          longitude > 180) {
        throw const FormatException('Road route geometry is invalid.');
      }
      points.add(LatLng(latitude, longitude));
    }

    final distanceMeters = (json['distance_meters'] as num?)?.toInt();
    final durationSeconds = (json['duration_seconds'] as num?)?.toInt();
    if (distanceMeters == null ||
        distanceMeters <= 0 ||
        durationSeconds == null ||
        durationSeconds <= 0) {
      throw const FormatException('Road route metrics are unavailable.');
    }

    final target = json['target'] as String?;
    if (target != 'pickup' && target != 'destination') {
      throw const FormatException('Road route target is invalid.');
    }

    return DriverNavigationRoute(
      rideId: json['ride_id'] as String? ?? '',
      target: target!,
      targetName: json['target_name'] as String? ?? 'Trip location',
      distanceMeters: distanceMeters,
      durationSeconds: durationSeconds,
      points: List.unmodifiable(points),
    );
  }
}
