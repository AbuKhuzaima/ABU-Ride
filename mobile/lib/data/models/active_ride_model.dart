/// Location information for pickup or destination in a ride.
class RideLandmarkPoint {
  final String? id;
  final String? code;
  final String name;
  final String campus;
  final double? latitude;
  final double? longitude;
  final String locationType; // 'LANDMARK' or 'CUSTOM_PIN'
  final String? pickupInstructions;

  const RideLandmarkPoint({
    this.id,
    this.code,
    required this.name,
    required this.campus,
    this.latitude,
    this.longitude,
    this.locationType = 'LANDMARK',
    this.pickupInstructions,
  });

  bool get isCustomPin => locationType.toUpperCase() == 'CUSTOM_PIN';
  bool get isLandmark => locationType.toUpperCase() == 'LANDMARK';

  factory RideLandmarkPoint.fromJson(Map<String, dynamic> json) {
    double? lat;
    double? lng;

    // 1. Direct latitude / longitude (legacy / fixture compatibility)
    if (json['latitude'] != null) {
      lat = (json['latitude'] as num?)?.toDouble();
    }
    if (json['longitude'] != null) {
      lng = (json['longitude'] as num?)?.toDouble();
    }

    // 2. GeoJSON coordinates: [longitude, latitude]
    final rawCoords = json['coordinates'] ?? json['location']?['coordinates'];
    if (rawCoords is List && rawCoords.length >= 2) {
      final first = rawCoords[0];
      final second = rawCoords[1];
      if (first is num) lng ??= first.toDouble();
      if (second is num) lat ??= second.toDouble();
    }

    final rawType = json['location_type'] as String?;
    final inferredType = (rawType != null && rawType.isNotEmpty)
        ? rawType.toUpperCase()
        : ((json['id'] == null && json['code'] == null)
            ? 'CUSTOM_PIN'
            : 'LANDMARK');

    return RideLandmarkPoint(
      id: json['id'] as String? ?? json['_id'] as String?,
      code: json['code'] as String?,
      name: json['name'] as String? ?? 'Campus Landmark',
      campus: json['campus'] as String? ?? 'SAMARU',
      latitude: lat,
      longitude: lng,
      locationType: inferredType,
      pickupInstructions: json['pickup_instructions'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (id != null) 'id': id,
      if (code != null) 'code': code,
      'name': name,
      'campus': campus,
      'location_type': locationType,
      if (pickupInstructions != null) 'pickup_instructions': pickupInstructions,
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
      if (longitude != null && latitude != null)
        'coordinates': [longitude, latitude],
    };
  }
}

/// Sanitized ride record matching OpenAPI 3.1.0 `Ride` schema.
class RideModel {
  final String id;
  final String? rideCode;
  final String? quoteId;
  final String
      status; // REQUESTING, DRIVER_ASSIGNED, DRIVER_ARRIVED, TRIP_IN_PROGRESS, COMPLETED, CANCELLED
  final String? passengerId;
  final String? passengerType;
  final Map<String, dynamic>? passenger;
  final String? driverId;
  final RideLandmarkPoint pickup;
  final RideLandmarkPoint destination;
  final double fareAmount;
  final String fareCurrency;
  final String vehicleCategory;
  final int? distanceMeters;
  final int? durationSeconds;
  final Map<String, dynamic>? fareBreakdown;
  final String? priceLockHash;
  final Map<String, dynamic>? driverInfo;
  final Map<String, dynamic>? vehicleInfo;
  final Map<String, dynamic>? rating;
  final String? notes;
  final String? cancellationReason;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? completedAt;
  final DateTime? cancelledAt;

  const RideModel({
    required this.id,
    this.rideCode,
    this.quoteId,
    required this.status,
    this.passengerId,
    this.passengerType,
    this.passenger,
    this.driverId,
    required this.pickup,
    required this.destination,
    required this.fareAmount,
    required this.fareCurrency,
    required this.vehicleCategory,
    this.distanceMeters,
    this.durationSeconds,
    this.fareBreakdown,
    this.priceLockHash,
    this.driverInfo,
    this.vehicleInfo,
    this.rating,
    this.notes,
    this.cancellationReason,
    this.createdAt,
    this.updatedAt,
    this.completedAt,
    this.cancelledAt,
  });

  bool get isRequesting => status == 'REQUESTING';
  bool get isDriverAssigned => status == 'DRIVER_ASSIGNED';
  bool get isDriverArrived => status == 'DRIVER_ARRIVED';
  bool get isInProgress => status == 'TRIP_IN_PROGRESS';
  bool get isCompleted => status == 'COMPLETED';
  bool get isCancelled => status == 'CANCELLED';
  bool get isTerminal => isCompleted || isCancelled;

  double get fare => fareAmount;
  String get campus => pickup.campus;

  bool get hasRating => rating != null;
  int? get ratingStars => (rating?['stars'] as num?)?.toInt();
  String? get ratingFeedback => rating?['feedback'] as String?;

  /// Evaluates whether the passenger can initiate a cancellation request
  /// according to backend business rules (strictly permitted in REQUESTING,
  /// DRIVER_ASSIGNED, and DRIVER_ARRIVED states; prohibited once TRIP_IN_PROGRESS or terminal).
  /// Note: The backend remains strictly authoritative upon submission.
  bool get canBeCancelledByPassenger =>
      !isTerminal &&
      !isInProgress &&
      (isRequesting || isDriverAssigned || isDriverArrived);

  String get driverName => driverInfo?['name'] as String? ?? 'Assigned Driver';
  String? get driverPhone => driverInfo?['phone'] as String?;
  String get vehiclePlate => vehicleInfo?['plate_number'] as String? ?? '';
  String? get vehiclePlateNumber =>
      vehiclePlate.isNotEmpty ? vehiclePlate : null;
  String get passengerName =>
      passenger?['name'] as String? ?? 'Campus Passenger';
  String? get passengerPhone => passenger?['phone'] as String?;
  String? get pickupInstructions =>
      pickup.pickupInstructions ??
      (notes != null && notes!.isNotEmpty ? notes : null);

  factory RideModel.fromJson(Map<String, dynamic> json) {
    final fareObj = json['fare'];
    double amount = 0.0;
    String currency = 'NGN';
    Map<String, dynamic>? rawFareBreakdown;

    if (fareObj is Map<String, dynamic>) {
      rawFareBreakdown = fareObj;
      // Prioritize total_fare from real backend, fallback to amount, then raw_total
      amount = (fareObj['total_fare'] as num?)?.toDouble() ??
          (fareObj['amount'] as num?)?.toDouble() ??
          (fareObj['raw_total'] as num?)?.toDouble() ??
          0.0;
      currency = fareObj['currency'] as String? ?? 'NGN';
    } else if (fareObj is num) {
      amount = fareObj.toDouble();
    } else if (json['fare_amount'] != null && json['fare_amount'] is num) {
      amount = (json['fare_amount'] as num).toDouble();
    }

    DateTime? parsedCreatedAt;
    if (json['created_at'] != null) {
      try {
        parsedCreatedAt = DateTime.parse(json['created_at'] as String);
      } catch (_) {}
    }

    DateTime? parsedUpdatedAt;
    if (json['updated_at'] != null) {
      try {
        parsedUpdatedAt = DateTime.parse(json['updated_at'] as String);
      } catch (_) {}
    }

    DateTime? parsedCompletedAt;
    if (json['completed_at'] != null) {
      try {
        parsedCompletedAt = DateTime.parse(json['completed_at'] as String);
      } catch (_) {}
    }

    DateTime? parsedCancelledAt;
    if (json['cancelled_at'] != null) {
      try {
        parsedCancelledAt = DateTime.parse(json['cancelled_at'] as String);
      } catch (_) {}
    }

    return RideModel(
      id: json['id'] as String? ?? json['_id'] as String? ?? '',
      rideCode: json['ride_code'] as String?,
      quoteId: json['quote_id'] as String?,
      status: json['status'] as String? ?? 'REQUESTING',
      passengerId: json['passenger_id'] as String?,
      passengerType: json['passenger_type'] as String?,
      passenger: json['passenger'] as Map<String, dynamic>?,
      driverId: json['driver_id'] as String?,
      pickup: RideLandmarkPoint.fromJson(
          json['pickup'] as Map<String, dynamic>? ?? {}),
      destination: RideLandmarkPoint.fromJson(
          json['destination'] as Map<String, dynamic>? ?? {}),
      fareAmount: amount,
      fareCurrency: currency,
      vehicleCategory: json['vehicle_category'] as String? ?? 'TRICYCLE',
      distanceMeters: (json['distance_meters'] as num?)?.toInt(),
      durationSeconds: (json['duration_seconds'] as num?)?.toInt(),
      fareBreakdown: rawFareBreakdown,
      priceLockHash: json['price_lock_hash'] as String?,
      driverInfo: json['driver_info'] as Map<String, dynamic>?,
      vehicleInfo: json['vehicle_info'] as Map<String, dynamic>?,
      rating: json['rating'] as Map<String, dynamic>?,
      notes: json['notes'] as String?,
      cancellationReason: json['cancellation_reason'] as String?,
      createdAt: parsedCreatedAt,
      updatedAt: parsedUpdatedAt,
      completedAt: parsedCompletedAt,
      cancelledAt: parsedCancelledAt,
    );
  }
}

/// Response wrapper matching OpenAPI 3.1.0 `ActiveRideResponse`.
class ActiveRideResponseModel {
  final RideModel? activeRide;

  const ActiveRideResponseModel({this.activeRide});

  bool get hasActiveRide => activeRide != null;

  factory ActiveRideResponseModel.fromJson(Map<String, dynamic> json) {
    final rawActive = json['active_ride'];
    if (rawActive is Map<String, dynamic>) {
      return ActiveRideResponseModel(activeRide: RideModel.fromJson(rawActive));
    }
    return const ActiveRideResponseModel(activeRide: null);
  }
}
