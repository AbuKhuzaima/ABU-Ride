import 'user_model.dart';

/// Authentication response DTO matching OpenAPI 3.1.0 `AuthResponse` schema.
class AuthResponseModel {
  final String message;
  final String accessToken;
  final String tokenType;
  final int expiresInMinutes;
  final UserModel user;

  const AuthResponseModel({
    required this.message,
    required this.accessToken,
    required this.tokenType,
    required this.expiresInMinutes,
    required this.user,
  });

  factory AuthResponseModel.fromJson(Map<String, dynamic> json) {
    return AuthResponseModel(
      message: json['message'] as String? ?? '',
      accessToken: json['access_token'] as String? ?? '',
      tokenType: json['token_type'] as String? ?? 'Bearer',
      expiresInMinutes: (json['expires_in_minutes'] as num?)?.toInt() ?? 1440,
      user: UserModel.fromJson(json['user'] as Map<String, dynamic>? ?? {}),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'message': message,
      'access_token': accessToken,
      'token_type': tokenType,
      'expires_in_minutes': expiresInMinutes,
      'user': user.toJson(),
    };
  }
}
