import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

/// Utility class for safely launching native dialer without telephony permissions.
class PhoneDialer {
  /// Clean and format a phone number string for telephony URI.
  static String? sanitizePhoneNumber(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    // Preserve optional leading '+', then keep only numeric digits
    final hasPlus = trimmed.startsWith('+');
    final digitsOnly = trimmed.replaceAll(RegExp(r'[^\d]'), '');
    if (digitsOnly.length < 5) return null;

    return hasPlus ? '+$digitsOnly' : digitsOnly;
  }

  /// Launch native telephone dialer with the target phone number.
  /// Returns a record: (success: bool, errorMessage: String?)
  static Future<({bool success, String? errorMessage})> dial(
    String? rawPhoneNumber, {
    String recipientLabel = 'contact',
  }) async {
    final sanitized = sanitizePhoneNumber(rawPhoneNumber);
    if (sanitized == null) {
      return (
        success: false,
        errorMessage: 'Valid $recipientLabel phone number is not available.',
      );
    }

    final uri = Uri(scheme: 'tel', path: sanitized);

    try {
      final canLaunch = await canLaunchUrl(uri);
      if (!canLaunch) {
        return (
          success: false,
          errorMessage:
              'No compatible phone dialer application was found on this device.',
        );
      }

      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );

      if (!launched) {
        return (
          success: false,
          errorMessage: 'Unable to open telephone dialer.',
        );
      }

      return (success: true, errorMessage: null);
    } catch (e) {
      debugPrint('PhoneDialer error: $e');
      return (
        success: false,
        errorMessage: 'An error occurred while launching the phone dialer.',
      );
    }
  }
}
