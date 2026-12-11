import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Abstract contract for guest session persistence.
/// Enforces strict separation from authenticated user tokens (SEC-05).
abstract class IGuestStorageService {
  Future<void> saveGuestBookingSession({
    required String rideId,
    required String guestToken,
    required String quoteId,
  });
  Future<Map<String, String>?> getGuestBookingSession();
  Future<void> clearGuestBookingSession();
  Future<bool> hasActiveGuestSession();
}

/// Production implementation of guest session persistence.
class GuestStorageService implements IGuestStorageService {
  final FlutterSecureStorage _storage;

  static const String _keyGuestRideId = 'abu_guest_ride_id';
  static const String _keyGuestToken = 'abu_guest_booking_token';
  static const String _keyGuestQuoteId = 'abu_guest_quote_id';

  GuestStorageService({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
              iOptions:
                  IOSOptions(accessibility: KeychainAccessibility.first_unlock),
            );

  @override
  Future<void> saveGuestBookingSession({
    required String rideId,
    required String guestToken,
    required String quoteId,
  }) async {
    await _storage.write(key: _keyGuestRideId, value: rideId);
    await _storage.write(key: _keyGuestToken, value: guestToken);
    await _storage.write(key: _keyGuestQuoteId, value: quoteId);
  }

  @override
  Future<Map<String, String>?> getGuestBookingSession() async {
    final rideId = await _storage.read(key: _keyGuestRideId);
    final token = await _storage.read(key: _keyGuestToken);
    final quoteId = await _storage.read(key: _keyGuestQuoteId);

    if (rideId != null && token != null && quoteId != null) {
      return {
        'ride_id': rideId,
        'guest_token': token,
        'quote_id': quoteId,
      };
    }
    return null;
  }

  @override
  Future<void> clearGuestBookingSession() async {
    await _storage.delete(key: _keyGuestRideId);
    await _storage.delete(key: _keyGuestToken);
    await _storage.delete(key: _keyGuestQuoteId);
  }

  @override
  Future<bool> hasActiveGuestSession() async {
    final session = await getGuestBookingSession();
    return session != null;
  }
}
