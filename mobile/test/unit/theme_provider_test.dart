import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:abu_ride_mobile/core/storage/secure_storage_service.dart';
import 'package:abu_ride_mobile/core/theme/theme_provider.dart';

class MockStorageService implements ISecureStorageService {
  String? savedAuthToken;
  String? savedUserId;
  String? savedUserRole;
  String? savedThemeMode;
  String? savedActiveMode;

  @override
  Future<void> saveAuthToken(String token) async => savedAuthToken = token;

  @override
  Future<String?> getAuthToken() async => savedAuthToken;

  @override
  Future<void> saveUserId(String userId) async => savedUserId = userId;

  @override
  Future<String?> getUserId() async => savedUserId;

  @override
  Future<void> saveUserRole(String role) async => savedUserRole = role;

  @override
  Future<String?> getUserRole() async => savedUserRole;

  @override
  Future<void> clearAuthSession() async {
    savedAuthToken = null;
    savedUserId = null;
    savedUserRole = null;
  }

  @override
  Future<bool> hasValidAuthToken() async =>
      savedAuthToken != null && savedAuthToken!.isNotEmpty;

  @override
  Future<void> saveThemeMode(String mode) async => savedThemeMode = mode;

  @override
  Future<String?> getThemeMode() async => savedThemeMode;

  @override
  Future<void> saveActiveMode(String mode) async => savedActiveMode = mode;

  @override
  Future<String?> getActiveMode() async => savedActiveMode;
}

class FailingStorageService extends MockStorageService {
  @override
  Future<void> saveThemeMode(String mode) async {
    throw Exception('Storage write error');
  }

  @override
  Future<String?> getThemeMode() async {
    throw Exception('Storage read error');
  }
}

void main() {
  group('ThemeProvider', () {
    late MockStorageService storage;
    late ThemeProvider provider;

    setUp(() {
      storage = MockStorageService();
      provider = ThemeProvider(storageService: storage);
    });

    test('initial state defaults to ThemeMode.system and unloads until called',
        () {
      expect(provider.themeMode, ThemeMode.system);
      expect(provider.currentThemeLabel, 'System default');
      expect(provider.isLoaded, isFalse);
    });

    test(
        'setThemeMode updates themeMode, currentThemeLabel, and persists to storage',
        () async {
      var notified = 0;
      provider.addListener(() => notified++);

      await provider.setThemeMode(ThemeMode.dark);

      expect(provider.themeMode, ThemeMode.dark);
      expect(provider.currentThemeLabel, 'Dark');
      expect(storage.savedThemeMode, 'dark');
      expect(notified, 1);

      await provider.setThemeMode(ThemeMode.light);

      expect(provider.themeMode, ThemeMode.light);
      expect(provider.currentThemeLabel, 'Light');
      expect(storage.savedThemeMode, 'light');
      expect(notified, 2);

      await provider.setThemeMode(ThemeMode.system);

      expect(provider.themeMode, ThemeMode.system);
      expect(provider.currentThemeLabel, 'System default');
      expect(storage.savedThemeMode, 'system');
      expect(notified, 3);
    });

    test('setting the identical themeMode is a no-op', () async {
      var notified = 0;
      provider.addListener(() => notified++);

      await provider.setThemeMode(ThemeMode.system); // initial was system

      expect(notified, 0);
      expect(storage.savedThemeMode, isNull);
    });

    test('loadThemeMode correctly restores saved dark theme', () async {
      storage.savedThemeMode = 'dark';

      var notified = 0;
      provider.addListener(() => notified++);

      await provider.loadThemeMode();

      expect(provider.themeMode, ThemeMode.dark);
      expect(provider.currentThemeLabel, 'Dark');
      expect(provider.isLoaded, isTrue);
      expect(notified, 1);
    });

    test('loadThemeMode correctly restores saved light theme', () async {
      storage.savedThemeMode = 'light';

      await provider.loadThemeMode();

      expect(provider.themeMode, ThemeMode.light);
      expect(provider.currentThemeLabel, 'Light');
      expect(provider.isLoaded, isTrue);
    });

    test('loadThemeMode defaults to system on unrecognized or null string',
        () async {
      storage.savedThemeMode = 'unknown_value';

      await provider.loadThemeMode();

      expect(provider.themeMode, ThemeMode.system);
      expect(provider.isLoaded, isTrue);
    });

    test('storage read failure gracefully falls back to system mode', () async {
      final failingStorage = FailingStorageService();
      final failingProvider = ThemeProvider(storageService: failingStorage);

      await failingProvider.loadThemeMode();

      expect(failingProvider.themeMode, ThemeMode.system);
      expect(failingProvider.isLoaded, isTrue);
    });

    test('storage write failure updates in-memory state without crashing',
        () async {
      final failingStorage = FailingStorageService();
      final failingProvider = ThemeProvider(storageService: failingStorage);

      await failingProvider.setThemeMode(ThemeMode.dark);

      expect(failingProvider.themeMode, ThemeMode.dark);
    });

    testWidgets('isDarkMode reflects context and manual mode overrides',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          darkTheme: ThemeData.dark(),
          themeMode: ThemeMode.light,
          home: Builder(
            builder: (context) {
              expect(provider.isDarkMode(context), isFalse);
              return const SizedBox();
            },
          ),
        ),
      );

      // Explicit dark mode
      await provider.setThemeMode(ThemeMode.dark);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              expect(provider.isDarkMode(context), isTrue);
              return const SizedBox();
            },
          ),
        ),
      );

      // Explicit light mode
      await provider.setThemeMode(ThemeMode.light);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              expect(provider.isDarkMode(context), isFalse);
              return const SizedBox();
            },
          ),
        ),
      );
    });
  });
}
