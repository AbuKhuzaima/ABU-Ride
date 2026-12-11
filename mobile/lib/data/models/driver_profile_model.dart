/// Vehicle details inside driver operational profile.
class VehicleDetailsModel {
  final String plateNumber;
  final String make;
  final String model;
  final String color;

  const VehicleDetailsModel({
    required this.plateNumber,
    required this.make,
    required this.model,
    required this.color,
  });

  factory VehicleDetailsModel.fromJson(Map<String, dynamic> json) {
    return VehicleDetailsModel(
      plateNumber: json['plate_number'] as String? ?? 'N/A',
      make: json['make'] as String? ?? '',
      model: json['model'] as String? ?? '',
      color: json['color'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'plate_number': plateNumber,
      'make': make,
      'model': model,
      'color': color,
    };
  }

  String get displayName => '$color $make $model ($plateNumber)'.trim();
}

/// Driver operational profile matching OpenAPI 3.1.0 `DriverOperationalProfile` schema.
class DriverProfileModel {
  final String driverId;
  final String approvalStatus; // APPROVED, PENDING, REJECTED, SUSPENDED
  final bool isApproved;
  final bool isActive;
  final bool isSuspended;
  final bool isAvailable;
  final String vehicleCategory; // TRICYCLE, SEDAN, MOTORCYCLE
  final VehicleDetailsModel vehicleDetails;
  final List<String> authorizedCampuses;
  final String? activeRideId;

  const DriverProfileModel({
    required this.driverId,
    required this.approvalStatus,
    required this.isApproved,
    required this.isActive,
    required this.isSuspended,
    required this.isAvailable,
    required this.vehicleCategory,
    required this.vehicleDetails,
    required this.authorizedCampuses,
    this.activeRideId,
  });

  bool get isOperational =>
      isApproved && isActive && !isSuspended && approvalStatus == 'APPROVED';
  bool get isPendingReview =>
      approvalStatus == 'PENDING' || (!isApproved && !isSuspended);

  factory DriverProfileModel.fromJson(Map<String, dynamic> json) {
    final rawCampuses = json['authorized_campuses'];
    final campuses = rawCampuses is List
        ? rawCampuses.map((e) => e.toString().toUpperCase()).toList()
        : <String>[];

    return DriverProfileModel(
      driverId: json['driver_id'] as String? ?? '',
      approvalStatus: json['approval_status'] as String? ?? 'PENDING',
      isApproved: json['is_approved'] as bool? ?? false,
      isActive: json['is_active'] as bool? ?? false,
      isSuspended: json['is_suspended'] as bool? ?? false,
      isAvailable: json['is_available'] as bool? ?? false,
      vehicleCategory: json['vehicle_category'] as String? ?? 'TRICYCLE',
      vehicleDetails: VehicleDetailsModel.fromJson(
        json['vehicle_details'] as Map<String, dynamic>? ?? {},
      ),
      authorizedCampuses: campuses,
      activeRideId: json['active_ride_id'] as String?,
    );
  }

  DriverProfileModel copyWith({
    String? driverId,
    String? approvalStatus,
    bool? isApproved,
    bool? isActive,
    bool? isSuspended,
    bool? isAvailable,
    String? vehicleCategory,
    VehicleDetailsModel? vehicleDetails,
    List<String>? authorizedCampuses,
    String? activeRideId,
  }) {
    return DriverProfileModel(
      driverId: driverId ?? this.driverId,
      approvalStatus: approvalStatus ?? this.approvalStatus,
      isApproved: isApproved ?? this.isApproved,
      isActive: isActive ?? this.isActive,
      isSuspended: isSuspended ?? this.isSuspended,
      isAvailable: isAvailable ?? this.isAvailable,
      vehicleCategory: vehicleCategory ?? this.vehicleCategory,
      vehicleDetails: vehicleDetails ?? this.vehicleDetails,
      authorizedCampuses: authorizedCampuses ?? this.authorizedCampuses,
      activeRideId: activeRideId ?? this.activeRideId,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'driver_id': driverId,
      'approval_status': approvalStatus,
      'is_approved': isApproved,
      'is_active': isActive,
      'is_suspended': isSuspended,
      'is_available': isAvailable,
      'vehicle_category': vehicleCategory,
      'vehicle_details': vehicleDetails.toJson(),
      'authorized_campuses': authorizedCampuses,
      'active_ride_id': activeRideId,
    };
  }
}
