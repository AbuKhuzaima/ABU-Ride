import 'package:flutter_test/flutter_test.dart';
import 'package:abu_ride_mobile/core/storage/guest_storage_service.dart';
import 'package:abu_ride_mobile/core/storage/secure_storage_service.dart';

/// In-memory mock storage implementation for unit testing.
class MockInMemoryStorageService
    implements ISecureStorageService, IGuestStorageService {
  final Map<String, String> _store = {};

  @override
  Future<void> saveAuthToken(String token) async =>
      _store['auth_token'] = token;

  @override
  Future<String?> getAuthToken() async => _store['auth_token'];

  @override
  Future<void> saveUserId(String userId) async => _store['user_id'] = userId;

  @override
  Future<String?> getUserId() async => _store['user_id'];

  @override
  Future<void> saveUserRole(String role) async => _store['user_role'] = role;

  @override
  Future<String?> getUserRole() async => _store['user_role'];

  @override
  Future<void> clearAuthSession() async {
    _store.remove('auth_token');
    _store.remove('user_id');
    _store.remove('user_role');
  }

  @override
  Future<bool> hasValidAuthToken() async =>
      _store['auth_token'] != null && _store['auth_token']!.isNotEmpty;

  @override
  Future<void> saveThemeMode(String mode) async => _store['theme_mode'] = mode;

  @override
  Future<String?> getThemeMode() async => _store['theme_mode'];

  @override
  Future<void> saveActiveMode(String mode) async =>
      _store['active_mode'] = mode;

  @override
  Future<String?> getActiveMode() async => _store['active_mode'];

  // Guest storage methods
  @override
  Future<void> saveGuestBookingSession({
    required String rideId,
    required String guestToken,
    required String quoteId,
  }) async {
    _store['guest_ride_id'] = rideId;
    _store['guest_token'] = guestToken;
    _store['guest_quote_id'] = quoteId;
  }

  @override
  Future<Map<String, String>?> getGuestBookingSession() async {
    final rideId = _store['guest_ride_id'];
    final token = _store['guest_token'];
    final quoteId = _store['guest_quote_id'];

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
    _store.remove('guest_ride_id');
    _store.remove('guest_token');
    _store.remove('guest_quote_id');
  }

  @override
  Future<bool> hasActiveGuestSession() async {
    return _store.containsKey('guest_ride_id') &&
        _store.containsKey('guest_token');
  }
}

void main() {
  group('Secure Storage & Guest Credential Isolation (SEC-05)', () {
    late MockInMemoryStorageService storage;

    setUp(() {
      storage = MockInMemoryStorageService();
    });

    test('Persists and restores authenticated JWT session credentials',
        () async {
      expect(await storage.hasValidAuthToken(), isFalse);

      await storage.saveAuthToken('mock_user_jwt_token_xyz');
      await storage.saveUserId('660c1a2f1b8a9c0012a1b001');
      await storage.saveUserRole('STUDENT');

      expect(await storage.hasValidAuthToken(), isTrue);
      expect(await storage.getAuthToken(), 'mock_user_jwt_token_xyz');
      expect(await storage.getUserId(), '660c1a2f1b8a9c0012a1b001');
      expect(await storage.getUserRole(), 'STUDENT');

      await storage.clearAuthSession();
      expect(await storage.hasValidAuthToken(), isFalse);
      expect(await storage.getAuthToken(), isNull);
    });

    test('Persists and restores guest booking session credentials', () async {
      expect(await storage.hasActiveGuestSession(), isFalse);

      await storage.saveGuestBookingSession(
        rideId: '671fd6251410f8fa8bc3201f',
        guestToken: 'guest_token_abc_123',
        quoteId: 'quote_789',
      );

      expect(await storage.hasActiveGuestSession(), isTrue);
      final session = await storage.getGuestBookingSession();
      expect(session!['ride_id'], '671fd6251410f8fa8bc3201f');
      expect(session['guest_token'], 'guest_token_abc_123');
      expect(session['quote_id'], 'quote_789');

      await storage.clearGuestBookingSession();
      expect(await storage.hasActiveGuestSession(), isFalse);
    });

    test(
        'Enforces strict isolation between authenticated JWT and guest credentials',
        () async {
      // 1. Establish both authenticated and guest credentials in parallel
      await storage.saveAuthToken('user_jwt_token_555');
      await storage.saveUserId('user_555');
      await storage.saveUserRole('STUDENT');

      await storage.saveGuestBookingSession(
        rideId: 'ride_guest_888',
        guestToken: 'guest_token_888',
        quoteId: 'quote_888',
      );

      expect(await storage.hasValidAuthToken(), isTrue);
      expect(await storage.hasActiveGuestSession(), isTrue);

      // 2. Clear authenticated session -> Guest session MUST remain intact
      await storage.clearAuthSession();
      expect(await storage.hasValidAuthToken(), isFalse);
      expect(await storage.getAuthToken(), isNull);
      expect(await storage.hasActiveGuestSession(), isTrue);
      final guestSession = await storage.getGuestBookingSession();
      expect(guestSession?['ride_id'], 'ride_guest_888');

      // 3. Clear guest session -> Authenticated session remains unaffected
      await storage.saveAuthToken('new_user_token_999');
      await storage.clearGuestBookingSession();
      expect(await storage.hasActiveGuestSession(), isFalse);
      expect(await storage.hasValidAuthToken(), isTrue);
      expect(await storage.getAuthToken(), 'new_user_token_999');
    });
  });
}
