import 'package:abu_ride_mobile/core/utils/campus_bounds.dart';
import 'package:abu_ride_mobile/core/utils/phone_dialer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PhoneDialer Sanitation & Formatting Tests', () {
    test('sanitizes Nigerian national format with spaces and dashes', () {
      final sanitized = PhoneDialer.sanitizePhoneNumber('0801 234-5678');
      expect(sanitized, equals('08012345678'));
    });

    test('preserves international leading plus with formatting characters', () {
      final sanitized = PhoneDialer.sanitizePhoneNumber('+234 (801) 234-5678');
      expect(sanitized, equals('+2348012345678'));
    });

    test('returns null for null, empty or whitespace-only strings', () {
      expect(PhoneDialer.sanitizePhoneNumber(null), isNull);
      expect(PhoneDialer.sanitizePhoneNumber(''), isNull);
      expect(PhoneDialer.sanitizePhoneNumber('   '), isNull);
    });

    test('returns null for strings without sufficient digits', () {
      expect(PhoneDialer.sanitizePhoneNumber('123'), isNull);
      expect(PhoneDialer.sanitizePhoneNumber('phone#'), isNull);
    });
  });

  group('CampusBounds Boundary & Distance Tests', () {
    test('validates coordinates within Samaru Campus boundary', () {
      // Senate Building: 11.1524, 7.6535
      expect(CampusBounds.isWithinCampus(11.1524, 7.6535, 'SAMARU'), isTrue);
      expect(CampusBounds.determineCampus(11.1524, 7.6535), equals('SAMARU'));
    });

    test('validates coordinates within Kongo Campus boundary', () {
      // Kongo Main Gate: 11.0850, 7.7150
      expect(CampusBounds.isWithinCampus(11.0850, 7.7150, 'KONGO'), isTrue);
      expect(CampusBounds.determineCampus(11.0850, 7.7150), equals('KONGO'));
    });

    test('rejects coordinates outside both campus boundaries', () {
      // Lagos coordinates
      expect(CampusBounds.isWithinCampus(6.5244, 3.3792, 'SAMARU'), isFalse);
      expect(CampusBounds.isWithinCampus(6.5244, 3.3792, 'KONGO'), isFalse);
      expect(CampusBounds.determineCampus(6.5244, 3.3792), isNull);
    });

    test('calculates accurate Haversine distance in meters', () {
      // Distance between two points ~700 meters apart on Samaru campus
      final dist = CampusBounds.distanceMeters(
        11.1524,
        7.6535,
        11.1578,
        7.6481,
      );
      expect(dist, greaterThan(600.0));
      expect(dist, lessThan(900.0));
    });

    test('detects proximity threshold violation (< 50 meters)', () {
      // Points ~15 meters apart
      final dist = CampusBounds.distanceMeters(
        11.15240,
        7.65350,
        11.15250,
        7.65355,
      );
      expect(dist, lessThan(50.0));
    });
  });
}
