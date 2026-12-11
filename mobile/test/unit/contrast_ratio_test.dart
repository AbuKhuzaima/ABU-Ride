import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:abu_ride_mobile/core/theme/app_theme.dart';
import 'package:abu_ride_mobile/data/models/active_ride_model.dart';
import 'package:abu_ride_mobile/shared/widgets/status_badge.dart';

/// Calculates W3C WCAG 2.1 relative luminance for a given Color.
double relativeLuminance(Color color) {
  double adjustComponent(double c) {
    return c <= 0.04045
        ? c / 12.92
        : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  }

  final r = adjustComponent((color.r * 255.0).round() / 255.0);
  final g = adjustComponent((color.g * 255.0).round() / 255.0);
  final b = adjustComponent((color.b * 255.0).round() / 255.0);

  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

/// Calculates the contrast ratio between two colors according to W3C specifications.
double contrastRatio(Color c1, Color c2) {
  final l1 = relativeLuminance(c1);
  final l2 = relativeLuminance(c2);
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  group('WCAG 2.1 Color Contrast Automated Verification', () {
    test('ABU Ride light brand palette contrast verification', () {
      // Primary Action Green on White
      final primaryOnWhite = contrastRatio(Colors.white, AppTheme.abuGreen);
      expect(primaryOnWhite, greaterThanOrEqualTo(4.5),
          reason:
              '#006B3F on white must satisfy WCAG AA normal text (>= 4.5:1)');

      // Primary Dark on White
      final darkGreenOnWhite =
          contrastRatio(AppTheme.abuGreenDark, Colors.white);
      expect(darkGreenOnWhite, greaterThanOrEqualTo(7.0),
          reason: '#004D2C on white must satisfy WCAG AAA (>= 7.0:1)');

      // Primary Dark on Container
      final darkGreenOnContainer =
          contrastRatio(AppTheme.abuGreenDark, const Color(0xFFE8F5E9));
      expect(darkGreenOnContainer, greaterThanOrEqualTo(7.0),
          reason: '#004D2C on container must satisfy WCAG AAA (>= 7.0:1)');

      // Dark Slate text on white
      final textOnWhite = contrastRatio(AppTheme.textPrimary, Colors.white);
      expect(textOnWhite, greaterThanOrEqualTo(7.0),
          reason: 'Primary text must satisfy WCAG AAA (>= 7.0:1)');
    });

    test('ABU Ride dark brand palette contrast verification', () {
      // Primary Brand Green (#10B981) on Dark Surface (#1E293B) - Expected: 5.77:1
      final primaryOnSurface =
          contrastRatio(AppTheme.darkPrimary, AppTheme.darkSurface);
      expect(primaryOnSurface, greaterThanOrEqualTo(4.5),
          reason:
              '#10B981 on #1E293B must satisfy WCAG AA normal text (>= 4.5:1). Actual: ${primaryOnSurface.toStringAsFixed(2)}:1');
      expect(primaryOnSurface, closeTo(5.77, 0.05));

      // Primary Text (#F8FAFC) on Dark Surface (#1E293B) - Expected: 13.98:1
      final textOnSurface =
          contrastRatio(AppTheme.darkTextPrimary, AppTheme.darkSurface);
      expect(textOnSurface, greaterThanOrEqualTo(7.0),
          reason:
              '#F8FAFC on #1E293B must satisfy WCAG AAA text (>= 7.0:1). Actual: ${textOnSurface.toStringAsFixed(2)}:1');
      expect(textOnSurface, closeTo(13.98, 0.05));

      // Secondary Text (#94A3B8) on Dark Surface (#1E293B) - Expected: 5.71:1
      final secondaryOnSurface =
          contrastRatio(AppTheme.darkTextSecondary, AppTheme.darkSurface);
      expect(secondaryOnSurface, greaterThanOrEqualTo(4.5),
          reason:
              '#94A3B8 on #1E293B must satisfy WCAG AA text (>= 4.5:1). Actual: ${secondaryOnSurface.toStringAsFixed(2)}:1');
      expect(secondaryOnSurface, closeTo(5.71, 0.05));

      // Primary Button Text (#0F172A) on Primary Emerald (#10B981) - Expected: 7.04:1
      final buttonTextOnPrimary =
          contrastRatio(AppTheme.darkBackground, AppTheme.darkPrimary);
      expect(buttonTextOnPrimary, greaterThanOrEqualTo(7.0),
          reason:
              '#0F172A on #10B981 must satisfy WCAG AAA (>= 7.0:1). Actual: ${buttonTextOnPrimary.toStringAsFixed(2)}:1');
      expect(buttonTextOnPrimary, closeTo(7.04, 0.05));

      // Gold Accent (#E5C158) on Dark Surface (#1E293B) - Expected: 8.43:1
      final goldOnSurface =
          contrastRatio(AppTheme.darkSecondary, AppTheme.darkSurface);
      expect(goldOnSurface, greaterThanOrEqualTo(7.0),
          reason:
              '#E5C158 on #1E293B must satisfy WCAG AAA (>= 7.0:1). Actual: ${goldOnSurface.toStringAsFixed(2)}:1');
      expect(goldOnSurface, closeTo(8.43, 0.05));

      // Error Text (#F87171) on Dark Error Container (#450A0A) - Expected: 5.84:1
      final errorOnContainer = contrastRatio(
          AppTheme.darkStatusErrorText, AppTheme.darkStatusErrorContainer);
      expect(errorOnContainer, greaterThanOrEqualTo(4.5),
          reason:
              '#F87171 on #450A0A must satisfy WCAG AA (>= 4.5:1). Actual: ${errorOnContainer.toStringAsFixed(2)}:1');
      expect(errorOnContainer, closeTo(5.84, 0.05));

      // Error Text (#F87171) on Dark Surface (#1E293B) - Expected: 5.29:1
      final errorOnSurface =
          contrastRatio(AppTheme.darkStatusErrorText, AppTheme.darkSurface);
      expect(errorOnSurface, greaterThanOrEqualTo(4.5),
          reason:
              '#F87171 on #1E293B must satisfy WCAG AA (>= 4.5:1). Actual: ${errorOnSurface.toStringAsFixed(2)}:1');
      expect(errorOnSurface, closeTo(5.29, 0.05));
    });

    test('Corrected error state contrast achieves >= 4.5:1 on light red', () {
      const lightRedBg = Color(0xFFFEE2E2);

      // Verify that old #DC2626 fails the AA requirement
      const oldErrorRed = Color(0xFFDC2626);
      final oldRatio = contrastRatio(oldErrorRed, lightRedBg);
      expect(oldRatio, lessThan(4.5),
          reason:
              'Documented fact: #DC2626 on #FEE2E2 is ~3.95:1 and fails AA');

      // Verify that corrected #B91C1C achieves WCAG AA
      final correctedRatio =
          contrastRatio(AppTheme.statusErrorText, lightRedBg);
      expect(correctedRatio, greaterThanOrEqualTo(4.5),
          reason:
              'Corrected #B91C1C on #FEE2E2 must achieve >= 4.5:1 for normal text');
      expect(correctedRatio, closeTo(5.30, 0.05));
    });

    test(
        'All StatusBadge pairings satisfy WCAG 2.1 AA in Light Mode (>= 4.5:1)',
        () {
      final badgesToTest = <String, StatusBadge>{
        'STUDENT': StatusBadge.role('STUDENT'),
        'STAFF': StatusBadge.role('STAFF'),
        'DRIVER': StatusBadge.role('DRIVER'),
        'ADMIN': StatusBadge.role('ADMIN'),
        'ONLINE': const StatusBadge.availability(true),
        'OFFLINE': const StatusBadge.availability(false),
        'REQUESTING': StatusBadge.rideStatus('REQUESTING'),
        'DRIVER_ASSIGNED': StatusBadge.rideStatus('DRIVER_ASSIGNED'),
        'TRIP_IN_PROGRESS': StatusBadge.rideStatus('TRIP_IN_PROGRESS'),
        'COMPLETED': StatusBadge.rideStatus('COMPLETED'),
        'CANCELLED': StatusBadge.rideStatus('CANCELLED'),
      };

      for (final entry in badgesToTest.entries) {
        final badge = entry.value;
        final ratio = contrastRatio(badge.textColor, badge.backgroundColor);
        expect(
          ratio,
          greaterThanOrEqualTo(4.5),
          reason:
              'StatusBadge Light "${entry.key}" (${badge.textColor} on ${badge.backgroundColor}) must satisfy WCAG AA (>= 4.5:1). Actual: ${ratio.toStringAsFixed(2)}:1',
        );
      }
    });

    test('All StatusBadge pairings satisfy WCAG 2.1 AA in Dark Mode (>= 4.5:1)',
        () {
      final expectedRatios = <String, double>{
        'STUDENT': 6.48,
        'STAFF': 5.68,
        'DRIVER': 8.55,
        'ADMIN': 8.97,
        'ONLINE': 7.88,
        'OFFLINE': 6.97,
        'REQUESTING': 8.97,
        'DRIVER_ASSIGNED': 6.48,
        'TRIP_IN_PROGRESS': 7.88,
        'COMPLETED': 6.97,
        'CANCELLED': 5.84,
      };

      final badgesToTest = <String, StatusBadge>{
        'STUDENT': StatusBadge.role('STUDENT'),
        'STAFF': StatusBadge.role('STAFF'),
        'DRIVER': StatusBadge.role('DRIVER'),
        'ADMIN': StatusBadge.role('ADMIN'),
        'ONLINE': const StatusBadge.availability(true),
        'OFFLINE': const StatusBadge.availability(false),
        'REQUESTING': StatusBadge.rideStatus('REQUESTING'),
        'DRIVER_ASSIGNED': StatusBadge.rideStatus('DRIVER_ASSIGNED'),
        'TRIP_IN_PROGRESS': StatusBadge.rideStatus('TRIP_IN_PROGRESS'),
        'COMPLETED': StatusBadge.rideStatus('COMPLETED'),
        'CANCELLED': StatusBadge.rideStatus('CANCELLED'),
      };

      for (final entry in badgesToTest.entries) {
        final badge = entry.value;
        final bg = badge.resolveBackgroundColor(isDark: true);
        final fg = badge.resolveTextColor(isDark: true);
        final ratio = contrastRatio(fg, bg);
        expect(
          ratio,
          greaterThanOrEqualTo(4.5),
          reason:
              'StatusBadge Dark "${entry.key}" ($fg on $bg) must satisfy WCAG AA (>= 4.5:1). Actual: ${ratio.toStringAsFixed(2)}:1',
        );
        expect(
          ratio,
          closeTo(expectedRatios[entry.key]!, 0.05),
          reason:
              'StatusBadge Dark "${entry.key}" expected ${expectedRatios[entry.key]}:1. Actual: ${ratio.toStringAsFixed(2)}:1',
        );
      }
    });

    test('Cancellation eligibility rules in RideModel', () {
      const pickup = RideLandmarkPoint(name: 'Origin', campus: 'SAMARU');
      const destination = RideLandmarkPoint(name: 'Dest', campus: 'SAMARU');

      // Supported states: REQUESTING, DRIVER_ASSIGNED, DRIVER_ARRIVED
      const requestingRide = RideModel(
        id: 'r1',
        status: 'REQUESTING',
        pickup: pickup,
        destination: destination,
        fareAmount: 200,
        fareCurrency: 'NGN',
        vehicleCategory: 'TRICYCLE',
      );
      expect(requestingRide.canBeCancelledByPassenger, isTrue);

      const assignedRide = RideModel(
        id: 'r2',
        status: 'DRIVER_ASSIGNED',
        pickup: pickup,
        destination: destination,
        fareAmount: 200,
        fareCurrency: 'NGN',
        vehicleCategory: 'TRICYCLE',
      );
      expect(assignedRide.canBeCancelledByPassenger, isTrue);

      const arrivedRide = RideModel(
        id: 'r3',
        status: 'DRIVER_ARRIVED',
        pickup: pickup,
        destination: destination,
        fareAmount: 200,
        fareCurrency: 'NGN',
        vehicleCategory: 'TRICYCLE',
      );
      expect(arrivedRide.canBeCancelledByPassenger, isTrue);

      // Unsupported states: TRIP_IN_PROGRESS, COMPLETED, CANCELLED
      const inProgressRide = RideModel(
        id: 'r4',
        status: 'TRIP_IN_PROGRESS',
        pickup: pickup,
        destination: destination,
        fareAmount: 200,
        fareCurrency: 'NGN',
        vehicleCategory: 'TRICYCLE',
      );
      expect(inProgressRide.canBeCancelledByPassenger, isFalse);

      const completedRide = RideModel(
        id: 'r5',
        status: 'COMPLETED',
        pickup: pickup,
        destination: destination,
        fareAmount: 200,
        fareCurrency: 'NGN',
        vehicleCategory: 'TRICYCLE',
      );
      expect(completedRide.canBeCancelledByPassenger, isFalse);

      const cancelledRide = RideModel(
        id: 'r6',
        status: 'CANCELLED',
        pickup: pickup,
        destination: destination,
        fareAmount: 200,
        fareCurrency: 'NGN',
        vehicleCategory: 'TRICYCLE',
      );
      expect(cancelledRide.canBeCancelledByPassenger, isFalse);
    });
  });
}
