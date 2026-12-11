import 'package:flutter/material.dart';
import '../storage/secure_storage_service.dart';

/// Central theme mode state management and persistence controller.
/// Supports Light, Dark, and System default appearance modes with instant UI updates.
class ThemeProvider extends ChangeNotifier {
  final ISecureStorageService _storageService;
  ThemeMode _themeMode = ThemeMode.system;
  bool _isLoaded = false;

  ThemeProvider({required ISecureStorageService storageService})
      : _storageService = storageService;

  ThemeMode get themeMode => _themeMode;
  bool get isLoaded => _isLoaded;

  /// User-friendly display label of the active theme setting.
  String get currentThemeLabel {
    switch (_themeMode) {
      case ThemeMode.light:
        return 'Light';
      case ThemeMode.dark:
        return 'Dark';
      case ThemeMode.system:
        return 'System default';
    }
  }

  /// Determines whether dark appearance is currently active given the context brightness.
  bool isDarkMode(BuildContext context) {
    if (_themeMode == ThemeMode.dark) return true;
    if (_themeMode == ThemeMode.light) return false;
    return MediaQuery.maybePlatformBrightnessOf(context) == Brightness.dark;
  }

  /// Restores the persisted theme preference from secure storage.
  Future<void> loadThemeMode() async {
    try {
      final savedMode = await _storageService.getThemeMode();
      if (savedMode == 'dark') {
        _themeMode = ThemeMode.dark;
      } else if (savedMode == 'light') {
        _themeMode = ThemeMode.light;
      } else {
        _themeMode = ThemeMode.system;
      }
    } catch (_) {
      _themeMode = ThemeMode.system;
    } finally {
      _isLoaded = true;
      notifyListeners();
    }
  }

  /// Sets and persists a new theme mode, updating the UI immediately.
  Future<void> setThemeMode(ThemeMode mode) async {
    if (_themeMode == mode) return;
    _themeMode = mode;
    notifyListeners();

    try {
      await _storageService.saveThemeMode(mode.name);
    } catch (_) {
      // Storage error gracefully caught; UI remains responsive
    }
  }
}
