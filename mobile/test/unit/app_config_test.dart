import 'package:flutter_test/flutter_test.dart';
import 'package:abu_ride_mobile/core/config/app_config.dart';

void main() {
  group('AppConfig Central Configuration Tests', () {
    test('Physical Android device resolves to PC LAN IP and correct API URL',
        () {
      final config = AppConfig.development(
        isAndroid: true,
        useEmulator: false,
      );

      expect(config.apiBaseUrl, equals('http://10.112.177.252:5000/api/v1'));
      expect(config.socketBaseUrl, equals('http://10.112.177.252:5000'));
      expect(config.environmentName, equals('development'));
    });

    test('AppConfig.physicalDevice convenience factory resolves to PC LAN IP',
        () {
      final config = AppConfig.physicalDevice();

      expect(config.apiBaseUrl, equals('http://10.112.177.252:5000/api/v1'));
      expect(config.socketBaseUrl, equals('http://10.112.177.252:5000'));
    });

    test('Android Emulator configuration resolves to 10.0.2.2:5000', () {
      final config = AppConfig.development(
        isAndroid: true,
        useEmulator: true,
      );

      expect(config.apiBaseUrl, equals('http://10.0.2.2:5000/api/v1'));
      expect(config.socketBaseUrl, equals('http://10.0.2.2:5000'));
    });

    test('AppConfig.emulator convenience factory resolves to 10.0.2.2:5000',
        () {
      final config = AppConfig.emulator();

      expect(config.apiBaseUrl, equals('http://10.0.2.2:5000/api/v1'));
      expect(config.socketBaseUrl, equals('http://10.0.2.2:5000'));
    });

    test('Desktop/Web platforms default to localhost:5000', () {
      final config = AppConfig.development(
        isAndroid: false,
      );

      expect(config.apiBaseUrl, equals('http://localhost:5000/api/v1'));
      expect(config.socketBaseUrl, equals('http://localhost:5000'));
    });

    test('Explicit customHost overrides platform and device defaults', () {
      final config = AppConfig.development(
        customHost: '192.168.1.100:8000',
        isAndroid: true,
        useEmulator: true,
      );

      expect(config.apiBaseUrl, equals('http://192.168.1.100:8000/api/v1'));
      expect(config.socketBaseUrl, equals('http://192.168.1.100:8000'));
    });

    test('Production factory configures HTTPS and expected timeouts', () {
      final config = AppConfig.production(domain: 'api.aburide.edu.ng');

      expect(config.apiBaseUrl, equals('https://api.aburide.edu.ng/api/v1'));
      expect(config.socketBaseUrl, equals('https://api.aburide.edu.ng'));
      expect(config.environmentName, equals('production'));
      expect(config.connectTimeout, equals(const Duration(seconds: 15)));
      expect(config.receiveTimeout, equals(const Duration(seconds: 20)));
    });
  });
}
