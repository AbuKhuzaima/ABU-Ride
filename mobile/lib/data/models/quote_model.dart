import 'active_ride_model.dart';

/// Detailed breakdown of calculated fare components.
/// Conforms to OpenAPI 3.1.0 `FareBreakdown` schema.
class FareBreakdownModel {
  final double baseFare;
  final double distanceFare;
  final double durationFare;
  final double minimumFare;
  final double rawTotal;
  final double totalFare;
  final String currency;

  const FareBreakdownModel({
    required this.baseFare,
    required this.distanceFare,
    required this.durationFare,
    required this.minimumFare,
    required this.rawTotal,
    required this.totalFare,
    this.currency = 'NGN',
  });

  factory FareBreakdownModel.fromJson(Map<String, dynamic> json) {
    return FareBreakdownModel(
      baseFare: (json['base_fare'] as num?)?.toDouble() ?? 0.0,
      distanceFare: (json['distance_fare'] as num?)?.toDouble() ?? 0.0,
      durationFare: (json['duration_fare'] as num?)?.toDouble() ?? 0.0,
      minimumFare: (json['minimum_fare'] as num?)?.toDouble() ?? 0.0,
      rawTotal: (json['raw_total'] as num?)?.toDouble() ?? 0.0,
      totalFare: (json['total_fare'] as num?)?.toDouble() ??
          (json['amount'] as num?)?.toDouble() ??
          0.0,
      currency: json['currency'] as String? ?? 'NGN',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'base_fare': baseFare,
      'distance_fare': distanceFare,
      'duration_fare': durationFare,
      'minimum_fare': minimumFare,
      'raw_total': rawTotal,
      'total_fare': totalFare,
      'currency': currency,
    };
  }
}

/// Fare quote model with route estimate and cryptographic price-lock integrity.
/// Conforms to OpenAPI 3.1.0 `FareQuote` schema and backend `sanitize_quote`.
class QuoteModel {
  final String id;
  final String? userId;
  final RideLandmarkPoint pickup;
  final RideLandmarkPoint destination;
  final String vehicleCategory;
  final int distanceMeters;
  final int durationSeconds;
  final FareBreakdownModel fareBreakdown;
  final String priceLockHash;
  final bool isExpired;
  final DateTime expiresAt;
  final DateTime createdAt;
  final String? guestBookingToken;

  const QuoteModel({
    required this.id,
    this.userId,
    required this.pickup,
    required this.destination,
    required this.vehicleCategory,
    required this.distanceMeters,
    required this.durationSeconds,
    required this.fareBreakdown,
    required this.priceLockHash,
    required this.isExpired,
    required this.expiresAt,
    required this.createdAt,
    this.guestBookingToken,
  });

  /// Total fare convenience getter.
  double get totalFare => fareBreakdown.totalFare;
  String get currency => fareBreakdown.currency;

  /// Returns remaining validity in seconds (clamped to 0 if expired).
  int get remainingSeconds {
    final diff = expiresAt.difference(DateTime.now()).inSeconds;
    return diff > 0 ? diff : 0;
  }

  /// Whether quote has expired based on wall-clock time or backend flag.
  bool get hasExpired => isExpired || DateTime.now().isAfter(expiresAt);

  /// Estimated distance in human-readable kilometers or meters.
  String get formattedDistance {
    if (distanceMeters >= 1000) {
      return '${(distanceMeters / 1000).toStringAsFixed(1)} km';
    }
    return '$distanceMeters m';
  }

  /// Estimated duration in human-readable minutes.
  String get formattedDuration {
    final minutes = (durationSeconds / 60).ceil();
    if (minutes < 1) return '< 1 min';
    return '$minutes mins';
  }

  factory QuoteModel.fromJson(Map<String, dynamic> json,
      {String? guestBookingToken}) {
    final rawFare = json['fare_breakdown'] ?? json['fare'] ?? {};
    final fareBreakdown = rawFare is Map<String, dynamic>
        ? FareBreakdownModel.fromJson(rawFare)
        : const FareBreakdownModel(
            baseFare: 0,
            distanceFare: 0,
            durationFare: 0,
            minimumFare: 0,
            rawTotal: 0,
            totalFare: 0,
          );

    DateTime expAt = DateTime.now().add(const Duration(minutes: 5));
    if (json['expires_at'] != null) {
      try {
        expAt = DateTime.parse(json['expires_at'] as String);
      } catch (_) {}
    }

    DateTime crAt = DateTime.now();
    if (json['created_at'] != null) {
      try {
        crAt = DateTime.parse(json['created_at'] as String);
      } catch (_) {}
    }

    return QuoteModel(
      id: json['id'] as String? ?? json['_id'] as String? ?? '',
      userId: json['user_id'] as String?,
      pickup: RideLandmarkPoint.fromJson(
          json['pickup'] as Map<String, dynamic>? ?? {}),
      destination: RideLandmarkPoint.fromJson(
          json['destination'] as Map<String, dynamic>? ?? {}),
      vehicleCategory: json['vehicle_category'] as String? ?? 'TRICYCLE',
      distanceMeters: (json['distance_meters'] as num?)?.toInt() ?? 0,
      durationSeconds: (json['duration_seconds'] as num?)?.toInt() ?? 0,
      fareBreakdown: fareBreakdown,
      priceLockHash: json['price_lock_hash'] as String? ?? '',
      isExpired: json['is_expired'] as bool? ?? false,
      expiresAt: expAt,
      createdAt: crAt,
      guestBookingToken:
          guestBookingToken ?? json['guest_booking_token'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      if (userId != null) 'user_id': userId,
      'pickup': pickup.toJson(),
      'destination': destination.toJson(),
      'vehicle_category': vehicleCategory,
      'distance_meters': distanceMeters,
      'duration_seconds': durationSeconds,
      'fare_breakdown': fareBreakdown.toJson(),
      'price_lock_hash': priceLockHash,
      'is_expired': isExpired,
      'expires_at': expiresAt.toIso8601String(),
      'created_at': createdAt.toIso8601String(),
      if (guestBookingToken != null) 'guest_booking_token': guestBookingToken,
    };
  }
}

/// Response wrapper for POST /api/v1/quotes.
class QuoteResponseModel {
  final String message;
  final QuoteModel quote;
  final String? guestBookingToken;

  const QuoteResponseModel({
    required this.message,
    required this.quote,
    this.guestBookingToken,
  });

  factory QuoteResponseModel.fromJson(Map<String, dynamic> json) {
    final quoteJson = json['quote'] as Map<String, dynamic>? ?? {};
    final token = json['guest_booking_token'] as String?;

    return QuoteResponseModel(
      message: json['message'] as String? ?? 'Fare quote generated.',
      quote: QuoteModel.fromJson(quoteJson, guestBookingToken: token),
      guestBookingToken: token,
    );
  }
}
