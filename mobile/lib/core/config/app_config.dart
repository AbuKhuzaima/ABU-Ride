import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;

/// Environment configuration for the ABU Ride mobile client.
/// Supports local loopback, Android Emulator, physical LAN devices, and production endpoints.
class AppConfig {
  /// Default LAN IP and port of the development workstation host for physical Android devices.
  static const String defaultPhysicalHost = '10.112.177.252:5000';

  /// Android emulator loopback alias to host machine.
  static const String defaultEmulatorHost = '10.0.2.2:5000';

  /// Desktop / localhost development host.
  static const String defaultDesktopHost = 'localhost:5000';

  final String apiBaseUrl;
  final String socketBaseUrl;
  final Duration connectTimeout;
  final Duration receiveTimeout;
  final String environmentName;

  const AppConfig({
    required this.apiBaseUrl,
    required this.socketBaseUrl,
    this.connectTimeout = const Duration(seconds: 10),
    this.receiveTimeout = const Duration(seconds: 15),
    this.environmentName = 'development',
  });

  /// Factory creating default development configuration based on client runtime platform and device mode.
  ///
  /// Resolution priority:
  /// 1. [customHost] parameter (if specified and non-empty).
  /// 2. Compile-time `--dart-define=API_HOST=...`.
  /// 3. If [useEmulator] is true or `--dart-define=USE_EMULATOR=true`:
  ///    - Uses [defaultEmulatorHost] (`10.0.2.2:5000`).
  /// 4. Android platform (physical device by default):
  ///    - Uses [defaultPhysicalHost] (`10.112.177.252:5000`) to connect over Wi-Fi/LAN.
  /// 5. Desktop/Web platforms:
  ///    - Uses [defaultDesktopHost] (`localhost:5000`).
  factory AppConfig.development({
    String? customHost,
    bool? useEmulator,
    bool? isAndroid,
  }) {
    const envHost = String.fromEnvironment('API_HOST');
    const envUseEmulator =
        bool.fromEnvironment('USE_EMULATOR', defaultValue: false);

    final effectiveUseEmulator = useEmulator ?? envUseEmulator;
    final effectiveIsAndroid = isAndroid ?? (!kIsWeb && Platform.isAndroid);

    String host;
    if (customHost != null && customHost.isNotEmpty) {
      host = customHost;
    } else if (envHost.isNotEmpty) {
      host = envHost;
    } else if (effectiveIsAndroid) {
      if (effectiveUseEmulator) {
        // Android emulator loopback alias to host machine
        host = defaultEmulatorHost;
      } else {
        // Physical Android device connecting to PC on local network
        host = defaultPhysicalHost;
      }
    } else {
      host = defaultDesktopHost;
    }

    final baseUrl = 'http://$host/api/v1';
    final socketUrl = 'http://$host';

    return AppConfig(
      apiBaseUrl: baseUrl,
      socketBaseUrl: socketUrl,
      environmentName: 'development',
    );
  }

  /// Convenience factory for Android Emulator development.
  factory AppConfig.emulator({String? host}) {
    return AppConfig.development(
      customHost: host ?? defaultEmulatorHost,
      useEmulator: true,
      isAndroid: true,
    );
  }

  /// Convenience factory for physical Android device development.
  factory AppConfig.physicalDevice({String? host}) {
    return AppConfig.development(
      customHost: host ?? defaultPhysicalHost,
      useEmulator: false,
      isAndroid: true,
    );
  }

  /// Production configuration placeholder.
  factory AppConfig.production({required String domain}) {
    return AppConfig(
      apiBaseUrl: 'https://$domain/api/v1',
      socketBaseUrl: 'https://$domain',
      environmentName: 'production',
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 20),
    );
  }
}
