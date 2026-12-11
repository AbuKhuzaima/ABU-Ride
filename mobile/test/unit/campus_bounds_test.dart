import 'package:flutter_test/flutter_test.dart';
import 'package:abu_ride_mobile/core/utils/campus_bounds.dart';

void main() {
  group('CampusBounds & Polygon Containment Tests (Milestone 5.2)', () {
    test('Campus polygons have valid closed topology with >= 3 vertices', () {
      expect(
          CampusBounds.samaruPolygon.vertices.length, greaterThanOrEqualTo(3));
      expect(
          CampusBounds.kongoPolygon.vertices.length, greaterThanOrEqualTo(3));
      expect(CampusBounds.samaruPolygon.campus, equals('SAMARU'));
      expect(CampusBounds.kongoPolygon.campus, equals('KONGO'));
    });

    test('Central Samaru academic landmarks fall within Samaru polygon', () {
      // Senate Building Roundabout (11.15230, 7.65240)
      expect(CampusBounds.isWithinPolygon(11.15230, 7.65240, 'SAMARU'), isTrue);

      // Kashim Ibrahim Library (11.15390, 7.65080)
      expect(CampusBounds.isWithinPolygon(11.15390, 7.65080, 'SAMARU'), isTrue);

      // Faculty of Engineering (11.15550, 7.64920)
      expect(CampusBounds.isWithinPolygon(11.15550, 7.64920, 'SAMARU'), isTrue);

      // Queen Amina Hall Gate (11.15280, 7.65700)
      expect(CampusBounds.isWithinPolygon(11.15280, 7.65700, 'SAMARU'), isTrue);
    });

    test('Perimeter gates fall within Samaru polygon service area', () {
      // Samaru Main Gate on Sokoto Road (11.16100, 7.64350)
      expect(CampusBounds.isWithinPolygon(11.16100, 7.64350, 'SAMARU'), isTrue);

      // Samaru North Gate (11.15780, 7.64810)
      expect(CampusBounds.isWithinPolygon(11.15780, 7.64810, 'SAMARU'), isTrue);

      // Samaru South Gate (11.14480, 7.65380)
      expect(CampusBounds.isWithinPolygon(11.14480, 7.65380, 'SAMARU'), isTrue);
    });

    test('Kongo campus landmarks fall within Kongo polygon', () {
      // Kongo Main Gate (11.08540, 7.71210)
      expect(CampusBounds.isWithinPolygon(11.08540, 7.71210, 'KONGO'), isTrue);

      // Faculty of Law Complex (11.08620, 7.71450)
      expect(CampusBounds.isWithinPolygon(11.08620, 7.71450, 'KONGO'), isTrue);

      // Faculty of Administration (11.08750, 7.71300)
      expect(CampusBounds.isWithinPolygon(11.08750, 7.71300, 'KONGO'), isTrue);

      // Kongo Conference Hotel (11.08410, 7.71600)
      expect(CampusBounds.isWithinPolygon(11.08410, 7.71600, 'KONGO'), isTrue);
    });

    test('Off-campus coordinates are rejected by campus polygons', () {
      // Zaria city centre (~8km south)
      expect(
          CampusBounds.isWithinPolygon(11.07000, 7.71000, 'SAMARU'), isFalse);
      expect(CampusBounds.isWithinPolygon(11.07000, 7.71000, 'KONGO'), isFalse);

      // Farmland north of Samaru (lat 11.175, lon 7.645)
      expect(
          CampusBounds.isWithinPolygon(11.17500, 7.64500, 'SAMARU'), isFalse);

      // Shika industrial axis
      expect(
          CampusBounds.isWithinPolygon(11.20000, 7.60000, 'SAMARU'), isFalse);
    });

    test('determineCampus correctly prioritizes high-precision polygons', () {
      expect(CampusBounds.determineCampus(11.15230, 7.65240), equals('SAMARU'));
      expect(CampusBounds.determineCampus(11.08540, 7.71210), equals('KONGO'));
      expect(CampusBounds.determineCampus(11.00000, 7.00000), isNull);
    });

    test('isWithinCampus strictPolygon toggle functions as expected', () {
      // Point in rectangular box but outside polygon (farmland north at 11.172, 7.645)
      expect(
        CampusBounds.isWithinCampus(11.17200, 7.64500, 'SAMARU',
            strictPolygon: false),
        isTrue,
      );
      expect(
        CampusBounds.isWithinCampus(11.17200, 7.64500, 'SAMARU',
            strictPolygon: true),
        isFalse,
      );
    });
  });
}
