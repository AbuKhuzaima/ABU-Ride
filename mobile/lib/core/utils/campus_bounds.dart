import 'dart:math' as math;

/// Point representation for geospatial polygon and boundary calculation.
class CampusPoint {
  final double latitude;
  final double longitude;

  const CampusPoint(this.latitude, this.longitude);
}

/// Campus bounding box for defensive coordinate verification.
class CampusBoundBox {
  final double minLat;
  final double maxLat;
  final double minLng;
  final double maxLng;
  final double defaultCenterLat;
  final double defaultCenterLng;
  final String displayName;

  const CampusBoundBox({
    required this.minLat,
    required this.maxLat,
    required this.minLng,
    required this.maxLng,
    required this.defaultCenterLat,
    required this.defaultCenterLng,
    required this.displayName,
  });

  bool contains(double lat, double lng) {
    return lat >= minLat && lat <= maxLat && lng >= minLng && lng <= maxLng;
  }
}

/// High-precision polygon service area representation using ray-casting containment.
class CampusPolygon {
  final String campus;
  final List<CampusPoint> vertices;

  const CampusPolygon({
    required this.campus,
    required this.vertices,
  });

  /// Standard Ray-Casting algorithm for point-in-polygon containment.
  bool contains(double lat, double lng) {
    if (vertices.length < 3) return false;
    final int n = vertices.length;
    bool inside = false;
    CampusPoint p1 = vertices[0];

    for (int i = 1; i <= n; i++) {
      final CampusPoint p2 = vertices[i % n];
      if ((p1.latitude > lat) != (p2.latitude > lat)) {
        final double xInters = (lat - p1.latitude) *
                (p2.longitude - p1.longitude) /
                (p2.latitude - p1.latitude) +
            p1.longitude;
        if (lng <= xInters) {
          inside = !inside;
        }
      }
      p1 = p2;
    }
    return inside;
  }
}

/// Authoritative Campus boundary definitions and geographic validation utilities for ABU campuses.
class CampusBounds {
  static const CampusBoundBox samaru = CampusBoundBox(
    minLat: 11.1300,
    maxLat: 11.1800,
    minLng: 7.6200,
    maxLng: 7.6800,
    defaultCenterLat: 11.1524,
    defaultCenterLng: 7.6535,
    displayName: 'Samaru Campus (Main)',
  );

  static const CampusBoundBox kongo = CampusBoundBox(
    minLat: 11.0600,
    maxLat: 11.1100,
    minLng: 7.6900,
    maxLng: 7.7400,
    defaultCenterLat: 11.0850,
    defaultCenterLng: 7.7150,
    displayName: 'Kongo Campus',
  );

  /// Authoritative Samaru Service Area Polygon
  static const CampusPolygon samaruPolygon = CampusPolygon(
    campus: 'SAMARU',
    vertices: [
      CampusPoint(11.16250, 7.64200), // Main Gate layby & Sokoto Rd entrance
      CampusPoint(
          11.16450, 7.63300), // IAR / Agric North-West research perimeter
      CampusPoint(11.16700, 7.64200), // North campus perimeter
      CampusPoint(
          11.16450, 7.65300), // North Gate / Samaru market transit terminal
      CampusPoint(11.15800, 7.66400), // Queen Amina / East staff quarters
      CampusPoint(11.15000, 7.66700), // Akenzua Hall / East campus boundary
      CampusPoint(11.14100, 7.66200), // Danfodio / Phase II perimeter
      CampusPoint(
          11.14000, 7.65400), // South Gate (Zaria Rd / Aviation link) layby
      CampusPoint(11.14100, 7.64600), // South-West perimeter / Dam road
      CampusPoint(11.14600, 7.63600), // West staff quarters
      CampusPoint(11.15500, 7.63500), // West campus perimeter
      CampusPoint(11.16250, 7.64200), // Close polygon
    ],
  );

  /// Authoritative Kongo Service Area Polygon
  static const CampusPolygon kongoPolygon = CampusPolygon(
    campus: 'KONGO',
    vertices: [
      CampusPoint(11.08900, 7.70600), // Gaskia Rd / Old Campus North-West
      CampusPoint(11.09300, 7.71600), // North / New Campus Gate layby
      CampusPoint(
          11.09200, 7.72200), // North-East (beyond Aliyu Musdafa / Sardauna)
      CampusPoint(11.08300, 7.72350), // East (behind Conference Hotel)
      CampusPoint(11.07950, 7.71800), // South-East perimeter
      CampusPoint(
          11.08200, 7.70850), // South / Kongo Main Gate (Zaria Rd) layby
      CampusPoint(11.08400, 7.70650), // Old Campus Gate transit bay
      CampusPoint(11.08900, 7.70600), // Close polygon
    ],
  );

  static CampusBoundBox forCampus(String campus) {
    if (campus.toUpperCase() == 'KONGO') return kongo;
    return samaru;
  }

  static CampusPolygon polygonForCampus(String campus) {
    if (campus.toUpperCase() == 'KONGO') return kongoPolygon;
    return samaruPolygon;
  }

  /// High-accuracy containment check using polygon service areas.
  static bool isWithinPolygon(double lat, double lng, String campus) {
    return polygonForCampus(campus).contains(lat, lng);
  }

  /// Check if coordinates are within campus. Supports polygon check with bounding box fallback.
  static bool isWithinCampus(
    double lat,
    double lng,
    String campus, {
    bool strictPolygon = false,
  }) {
    final box = forCampus(campus);
    if (!box.contains(lat, lng)) return false;
    if (strictPolygon) {
      return isWithinPolygon(lat, lng, campus);
    }
    return true;
  }

  /// Determine campus membership evaluating high-precision polygon first.
  static String? determineCampus(
    double lat,
    double lng, {
    bool requirePolygon = false,
  }) {
    if (samaruPolygon.contains(lat, lng)) return 'SAMARU';
    if (kongoPolygon.contains(lat, lng)) return 'KONGO';

    if (requirePolygon) return null;

    if (samaru.contains(lat, lng)) return 'SAMARU';
    if (kongo.contains(lat, lng)) return 'KONGO';
    return null;
  }

  /// Calculates geodesic distance between two coordinate pairs in meters.
  static double distanceMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const double r = 6371000.0;
    final double phi1 = lat1 * math.pi / 180.0;
    final double phi2 = lat2 * math.pi / 180.0;
    final double deltaPhi = (lat2 - lat1) * math.pi / 180.0;
    final double deltaLambda = (lon2 - lon1) * math.pi / 180.0;

    final double a = math.sin(deltaPhi / 2.0) * math.sin(deltaPhi / 2.0) +
        math.cos(phi1) *
            math.cos(phi2) *
            math.sin(deltaLambda / 2.0) *
            math.sin(deltaLambda / 2.0);
    final double c = 2.0 * math.atan2(math.sqrt(a), math.sqrt(1.0 - a));
    return r * c;
  }
}
