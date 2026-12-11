import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Abstract contract for secure credential storage.
abstract class ISecureStorageService {
  Future<void> saveAuthToken(String token);
  Future<String?> getAuthToken();
  Future<void> saveUserId(String userId);
  Future<String?> getUserId();
  Future<void> saveUserRole(String role);
  Future<String?> getUserRole();
  Future<void> clearAuthSession();
  Future<bool> hasValidAuthToken();
  Future<void> saveThemeMode(String mode);
  Future<String?> getThemeMode();
  Future<void> saveActiveMode(String mode);
  Future<String?> getActiveMode();
}

/// Production implementation backed by FlutterSecureStorage (Keychain on iOS, Keystore/EncryptedSharedPreferences on Android).
class SecureStorageService implements ISecureStorageService {
  final FlutterSecureStorage _storage;

  static const String _keyAuthToken = 'abu_auth_access_token';
  static const String _keyUserId = 'abu_auth_user_id';
  static const String _keyUserRole = 'abu_auth_user_role';
  static const String _keyThemeMode = 'abu_theme_mode';
  static const String _keyActiveMode = 'abu_active_mode';

  SecureStorageService({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
              iOptions:
                  IOSOptions(accessibility: KeychainAccessibility.first_unlock),
            );

  @override
  Future<void> saveAuthToken(String token) async {
    await _storage.write(key: _keyAuthToken, value: token);
  }

  @override
  Future<String?> getAuthToken() async {
    return await _storage.read(key: _keyAuthToken);
  }

  @override
  Future<void> saveUserId(String userId) async {
    await _storage.write(key: _keyUserId, value: userId);
  }

  @override
  Future<String?> getUserId() async {
    return await _storage.read(key: _keyUserId);
  }

  @override
  Future<void> saveUserRole(String role) async {
    await _storage.write(key: _keyUserRole, value: role);
  }

  @override
  Future<String?> getUserRole() async {
    return await _storage.read(key: _keyUserRole);
  }

  @override
  Future<void> clearAuthSession() async {
    await _storage.delete(key: _keyAuthToken);
    await _storage.delete(key: _keyUserId);
    await _storage.delete(key: _keyUserRole);
  }

  @override
  Future<bool> hasValidAuthToken() async {
    final token = await getAuthToken();
    return token != null && token.isNotEmpty;
  }

  @override
  Future<void> saveThemeMode(String mode) async {
    await _storage.write(key: _keyThemeMode, value: mode);
  }

  @override
  Future<String?> getThemeMode() async {
    return await _storage.read(key: _keyThemeMode);
  }

  @override
  Future<void> saveActiveMode(String mode) async {
    await _storage.write(key: _keyActiveMode, value: mode);
  }

  @override
  Future<String?> getActiveMode() async {
    return await _storage.read(key: _keyActiveMode);
  }
}
