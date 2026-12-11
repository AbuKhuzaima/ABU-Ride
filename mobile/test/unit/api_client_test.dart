import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:abu_ride_mobile/core/config/app_config.dart';
import 'package:abu_ride_mobile/core/errors/api_exception.dart';
import 'package:abu_ride_mobile/core/network/api_client.dart';
import 'package:abu_ride_mobile/core/storage/secure_storage_service.dart';

/// In-memory mock storage implementation for testing.
class MockSecureStorageService implements ISecureStorageService {
  String? _token;
  String? _userId;
  String? _role;

  @override
  Future<void> saveAuthToken(String token) async => _token = token;

  @override
  Future<String?> getAuthToken() async => _token;

  @override
  Future<void> saveUserId(String userId) async => _userId = userId;

  @override
  Future<String?> getUserId() async => _userId;

  @override
  Future<void> saveUserRole(String role) async => _role = role;

  @override
  Future<String?> getUserRole() async => _role;

  @override
  Future<void> clearAuthSession() async {
    _token = null;
    _userId = null;
    _role = null;
  }

  @override
  Future<bool> hasValidAuthToken() async =>
      _token != null && _token!.isNotEmpty;

  String? _themeMode;
  String? _activeMode;

  @override
  Future<void> saveThemeMode(String mode) async => _themeMode = mode;

  @override
  Future<String?> getThemeMode() async => _themeMode;

  @override
  Future<void> saveActiveMode(String mode) async => _activeMode = mode;

  @override
  Future<String?> getActiveMode() async => _activeMode;
}

/// Simple deterministic mock HTTP client.
class MockHttpClient extends http.BaseClient {
  final Future<http.Response> Function(http.BaseRequest request) handler;

  MockHttpClient(this.handler);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await handler(request);
    return http.StreamedResponse(
      Stream.value(utf8.encode(response.body)),
      response.statusCode,
      headers: response.headers,
      reasonPhrase: response.reasonPhrase,
    );
  }
}

void main() {
  group('ApiClient Network & Error Handling [Mocked HTTP]', () {
    late MockSecureStorageService storage;
    const config = AppConfig(
      apiBaseUrl: 'http://localhost:5000/api/v1',
      socketBaseUrl: 'http://localhost:5000',
      connectTimeout: Duration(milliseconds: 500),
    );

    setUp(() {
      storage = MockSecureStorageService();
    });

    test('Injects Authorization Bearer token header when present', () async {
      await storage.saveAuthToken('test_jwt_token_12345');
      http.BaseRequest? capturedRequest;

      final mockHttp = MockHttpClient((request) async {
        capturedRequest = request;
        return http.Response(jsonEncode({'status': 'ok'}), 200);
      });

      final client = ApiClient(
        config: config,
        storageService: storage,
        httpClient: mockHttp,
      );

      final res = await client.get('/test-endpoint', requiresAuth: true);

      expect(res['status'], 'ok');
      expect(capturedRequest?.headers['Authorization'],
          'Bearer test_jwt_token_12345');
    });

    test(
        'Maps HTTP 401 Unauthorized to UnauthorizedException and triggers onUnauthorized callback',
        () async {
      bool unauthorizedCallbackFired = false;

      final mockHttp = MockHttpClient((request) async {
        return http.Response(
          jsonEncode({
            'error': {
              'code': 'TOKEN_EXPIRED',
              'message': 'Access token expired.',
            }
          }),
          401,
        );
      });

      final client = ApiClient(
        config: config,
        storageService: storage,
        httpClient: mockHttp,
        onUnauthorized: () {
          unauthorizedCallbackFired = true;
        },
      );

      expect(
        () => client.get('/protected-route'),
        throwsA(isA<UnauthorizedException>().having(
          (e) => e.code,
          'code',
          'TOKEN_EXPIRED',
        )),
      );

      // Verify callback triggered
      await Future.delayed(Duration.zero);
      expect(unauthorizedCallbackFired, isTrue);
    });

    test('Maps HTTP 403 Forbidden to ForbiddenException', () async {
      final mockHttp = MockHttpClient((request) async {
        return http.Response(
          jsonEncode({
            'error': {
              'code': 'PRIVILEGED_ROLE_REGISTRATION_DENIED',
              'message':
                  'Public registration cannot grant privileged role DRIVER.',
            }
          }),
          403,
        );
      });

      final client = ApiClient(
        config: config,
        storageService: storage,
        httpClient: mockHttp,
      );

      expect(
        () => client.post('/auth/register',
            body: {'role': 'DRIVER'}, requiresAuth: false),
        throwsA(isA<ForbiddenException>().having(
          (e) => e.message,
          'message',
          contains('Public registration cannot grant privileged role DRIVER'),
        )),
      );
    });

    test(
        'Maps HTTP 409 Conflict to ConflictException (SEC-04 active ride check)',
        () async {
      final mockHttp = MockHttpClient((request) async {
        return http.Response(
          jsonEncode({
            'error': {
              'code': 'ACTIVE_RIDE_ALREADY_EXISTS',
              'message': 'Passenger already has an active ride in progress.',
            }
          }),
          409,
        );
      });

      final client = ApiClient(
        config: config,
        storageService: storage,
        httpClient: mockHttp,
      );

      expect(
        () => client.post('/rides/book', body: {'quote_id': 'quote_123'}),
        throwsA(isA<ConflictException>().having(
          (e) => e.code,
          'code',
          'ACTIVE_RIDE_ALREADY_EXISTS',
        )),
      );
    });

    test('Maps SocketException to NetworkException', () async {
      final mockHttp = MockHttpClient((request) async {
        throw const SocketException('Connection refused');
      });

      final client = ApiClient(
        config: config,
        storageService: storage,
        httpClient: mockHttp,
      );

      expect(
        () => client.get('/health', requiresAuth: false),
        throwsA(isA<NetworkException>().having(
          (e) => e.message,
          'message',
          contains('Please check campus Wi-Fi or mobile data'),
        )),
      );
    });

    test('Maps timeout to NetworkException with TIMEOUT_ERROR code', () async {
      final mockHttp = MockHttpClient((request) async {
        await Future.delayed(const Duration(milliseconds: 700));
        return http.Response('{"status": "ok"}', 200);
      });

      final client = ApiClient(
        config: config,
        storageService: storage,
        httpClient: mockHttp,
      );

      expect(
        () => client.get('/health', requiresAuth: false),
        throwsA(isA<NetworkException>().having(
          (e) => e.code,
          'code',
          'TIMEOUT_ERROR',
        )),
      );
    });
  });
}
