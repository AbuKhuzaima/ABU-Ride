import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../constants/api_constants.dart';
import '../errors/api_exception.dart';
import '../storage/secure_storage_service.dart';

/// Centralized HTTP client managing authentication headers, timeouts,
/// and backend error envelope parsing for ABU Ride mobile client.
class ApiClient {
  final AppConfig config;
  final ISecureStorageService storageService;
  final http.Client _httpClient;
  final void Function()? onUnauthorized;

  ApiClient({
    required this.config,
    required this.storageService,
    http.Client? httpClient,
    this.onUnauthorized,
  }) : _httpClient = httpClient ?? http.Client();

  /// Send a GET request.
  Future<dynamic> get(
    String endpoint, {
    Map<String, String>? headers,
    Map<String, dynamic>? queryParams,
    bool requiresAuth = true,
  }) async {
    return _sendRequest(
      method: 'GET',
      endpoint: endpoint,
      headers: headers,
      queryParams: queryParams,
      requiresAuth: requiresAuth,
    );
  }

  /// Send a POST request.
  Future<dynamic> post(
    String endpoint, {
    dynamic body,
    Map<String, String>? headers,
    Map<String, dynamic>? queryParams,
    bool requiresAuth = true,
  }) async {
    return _sendRequest(
      method: 'POST',
      endpoint: endpoint,
      body: body,
      headers: headers,
      queryParams: queryParams,
      requiresAuth: requiresAuth,
    );
  }

  /// Send a PUT request.
  Future<dynamic> put(
    String endpoint, {
    dynamic body,
    Map<String, String>? headers,
    Map<String, dynamic>? queryParams,
    bool requiresAuth = true,
  }) async {
    return _sendRequest(
      method: 'PUT',
      endpoint: endpoint,
      body: body,
      headers: headers,
      queryParams: queryParams,
      requiresAuth: requiresAuth,
    );
  }

  /// Send a PATCH request.
  Future<dynamic> patch(
    String endpoint, {
    dynamic body,
    Map<String, String>? headers,
    Map<String, dynamic>? queryParams,
    bool requiresAuth = true,
  }) async {
    return _sendRequest(
      method: 'PATCH',
      endpoint: endpoint,
      body: body,
      headers: headers,
      queryParams: queryParams,
      requiresAuth: requiresAuth,
    );
  }

  /// Internal dispatcher handling header injection, timeouts, and error parsing.
  Future<dynamic> _sendRequest({
    required String method,
    required String endpoint,
    dynamic body,
    Map<String, String>? headers,
    Map<String, dynamic>? queryParams,
    required bool requiresAuth,
  }) async {
    final uri = _buildUri(endpoint, queryParams);
    final requestHeaders = await _buildHeaders(headers, requiresAuth);

    try {
      http.Response response;

      final requestFuture = _executeHttpCall(
        method: method,
        uri: uri,
        headers: requestHeaders,
        body: body,
      );

      response = await requestFuture.timeout(config.connectTimeout);

      return _handleResponse(response);
    } on SocketException catch (e) {
      throw NetworkException(
        message:
            'Network connection failure. Please check campus Wi-Fi or mobile data.',
        details: e.message,
      );
    } on TimeoutException {
      throw const NetworkException(
        message: 'Request timed out waiting for server response.',
        code: 'TIMEOUT_ERROR',
      );
    } on FormatException catch (e) {
      throw ApiException(
        message: 'Malformed response received from server.',
        code: 'MALFORMED_RESPONSE',
        statusCode: 500,
        details: e.message,
      );
    }
  }

  Future<http.Response> _executeHttpCall({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    dynamic body,
  }) {
    final encodedBody = body != null ? jsonEncode(body) : null;

    switch (method.toUpperCase()) {
      case 'GET':
        return _httpClient.get(uri, headers: headers);
      case 'POST':
        return _httpClient.post(uri, headers: headers, body: encodedBody);
      case 'PUT':
        return _httpClient.put(uri, headers: headers, body: encodedBody);
      case 'PATCH':
        return _httpClient.patch(uri, headers: headers, body: encodedBody);
      case 'DELETE':
        return _httpClient.delete(uri, headers: headers, body: encodedBody);
      default:
        throw ArgumentError('Unsupported HTTP method: $method');
    }
  }

  Uri _buildUri(String endpoint, Map<String, dynamic>? queryParams) {
    final rawUrl = '${config.apiBaseUrl}$endpoint';
    final baseUri = Uri.parse(rawUrl);

    if (queryParams != null && queryParams.isNotEmpty) {
      final stringParams = queryParams.map((k, v) => MapEntry(k, v.toString()));
      return baseUri.replace(queryParameters: stringParams);
    }
    return baseUri;
  }

  Future<Map<String, String>> _buildHeaders(
    Map<String, String>? customHeaders,
    bool requiresAuth,
  ) async {
    final headers = <String, String>{
      ApiConstants.headerContentType: ApiConstants.contentTypeJson,
      'Accept': ApiConstants.contentTypeJson,
    };

    if (requiresAuth) {
      final token = await storageService.getAuthToken();
      if (token != null && token.isNotEmpty) {
        headers[ApiConstants.headerAuthorization] = 'Bearer $token';
      }
    }

    if (customHeaders != null) {
      headers.addAll(customHeaders);
    }

    return headers;
  }

  dynamic _handleResponse(http.Response response) {
    final statusCode = response.statusCode;
    final bodyString = response.body.trim();

    dynamic parsedJson;
    if (bodyString.isNotEmpty) {
      try {
        parsedJson = jsonDecode(bodyString);
      } catch (_) {
        parsedJson = null;
      }
    }

    if (statusCode >= 200 && statusCode < 300) {
      return parsedJson;
    }

    // Process error envelopes
    final jsonMap =
        parsedJson is Map<String, dynamic> ? parsedJson : <String, dynamic>{};

    if (statusCode == 401) {
      onUnauthorized?.call();
      throw UnauthorizedException(
        message: _extractErrorMessage(jsonMap) ??
            'Authentication session invalid or expired.',
        code: _extractErrorCode(jsonMap) ?? 'UNAUTHORIZED',
        details: jsonMap['error']?['details'],
      );
    }

    if (statusCode == 403) {
      throw ForbiddenException(
        message: _extractErrorMessage(jsonMap) ?? 'Access denied.',
        code: _extractErrorCode(jsonMap) ?? 'FORBIDDEN',
        details: jsonMap['error']?['details'],
      );
    }

    if (statusCode == 409) {
      throw ConflictException(
        message: _extractErrorMessage(jsonMap) ??
            'Conflict with current resource state.',
        code: _extractErrorCode(jsonMap) ?? 'CONFLICT',
        details: jsonMap['error']?['details'],
      );
    }

    if (statusCode == 422) {
      throw UnprocessableException(
        message: _extractErrorMessage(jsonMap) ??
            'Request could not be processed by service validation.',
        code: _extractErrorCode(jsonMap) ?? 'UNPROCESSABLE_ENTITY',
        details: jsonMap['error']?['details'],
      );
    }

    throw ApiException.fromJson(statusCode, jsonMap);
  }

  String? _extractErrorMessage(Map<String, dynamic> json) {
    if (json['error'] is Map) {
      return json['error']['message'] as String?;
    }
    return json['message'] as String?;
  }

  String? _extractErrorCode(Map<String, dynamic> json) {
    if (json['error'] is Map) {
      return json['error']['code'] as String?;
    }
    return null;
  }

  void close() {
    _httpClient.close();
  }
}
