/// Base exception for API and network failures in ABU Ride mobile client.
class ApiException implements Exception {
  final String message;
  final String code;
  final int statusCode;
  final dynamic details;

  const ApiException({
    required this.message,
    required this.code,
    required this.statusCode,
    this.details,
  });

  /// Factory creating an ApiException from a backend JSON error response envelope:
  /// `{"error": {"code": "...", "message": "...", "details": ...}}`
  factory ApiException.fromJson(int statusCode, Map<String, dynamic> json) {
    final errorObj = json['error'];
    if (errorObj is Map<String, dynamic>) {
      return ApiException(
        message: errorObj['message'] as String? ??
            'An unexpected server error occurred.',
        code: errorObj['code'] as String? ?? 'UNKNOWN_ERROR',
        statusCode: statusCode,
        details: errorObj['details'],
      );
    }
    return ApiException(
      message: json['message'] as String? ?? 'An unexpected error occurred.',
      code: 'API_ERROR',
      statusCode: statusCode,
      details: json,
    );
  }

  @override
  String toString() => 'ApiException [$code] (HTTP $statusCode): $message';
}

/// Thrown when device has no network connection, DNS fails, or connection times out.
class NetworkException extends ApiException {
  const NetworkException({
    super.message =
        'Unable to connect to the ABU Ride server. Please verify campus Wi-Fi or mobile data.',
    super.code = 'NETWORK_ERROR',
    super.statusCode = 0,
    super.details,
  });
}

/// Thrown on HTTP 401: Token missing, invalid, or expired.
class UnauthorizedException extends ApiException {
  const UnauthorizedException({
    super.message = 'Session expired or invalid. Please log in again.',
    super.code = 'UNAUTHORIZED',
    super.statusCode = 401,
    super.details,
  });
}

/// Thrown on HTTP 403: Role or permission forbidden.
class ForbiddenException extends ApiException {
  const ForbiddenException({
    super.message = 'You do not have permission to access this resource.',
    super.code = 'FORBIDDEN',
    super.statusCode = 403,
    super.details,
  });
}

/// Thrown on HTTP 409: Conflict state (e.g. duplicate active ride or concurrent assignment).
class ConflictException extends ApiException {
  const ConflictException({
    required super.message,
    required super.code,
    super.statusCode = 409,
    super.details,
  });
}

/// Thrown on HTTP 422: Unprocessable entity (e.g. business validation restriction).
class UnprocessableException extends ApiException {
  const UnprocessableException({
    required super.message,
    required super.code,
    super.statusCode = 422,
    super.details,
  });
}
