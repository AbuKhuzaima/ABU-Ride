import '../../core/constants/api_constants.dart';
import '../../core/errors/api_exception.dart';
import '../../core/network/api_client.dart';
import '../models/active_ride_model.dart';
import '../models/driver_navigation_route_model.dart';
import '../models/driver_earnings_model.dart';
import '../models/driver_profile_model.dart';

/// Contract for driver operational actions and trip lifecycle transitions.
abstract class IDriverRepository {
  /// Fetch authenticated driver's operational profile.
  Future<DriverProfileModel> getDriverProfile();

  /// Update driver online/offline availability state.
  Future<bool> setAvailability(bool isAvailable);

  /// List requesting rides available for this driver to accept.
  Future<List<RideModel>> getAvailableOffers();

  /// Accept an offered ride request.
  Future<RideModel> acceptRide(String rideId);

  /// Report driver arrival at pickup landmark using verified device coordinates.
  Future<RideModel> reportArrival(
    String rideId, {
    required double latitude,
    required double longitude,
    DateTime? timestamp,
  });

  /// Ingest real-time driver GPS telemetry.
  Future<void> updateDriverLocation({
    required double latitude,
    required double longitude,
    double? heading,
    double? speed,
    DateTime? timestamp,
  });

  /// Calculate a real road route for the currently assigned ride.
  Future<DriverNavigationRoute> getNavigationRoute({
    required String rideId,
    required double latitude,
    required double longitude,
  });

  /// Transition assigned ride from DRIVER_ARRIVED -> TRIP_IN_PROGRESS.
  Future<RideModel> startTrip(String rideId);

  /// Transition active ride from TRIP_IN_PROGRESS -> COMPLETED.
  Future<RideModel> completeTrip(String rideId);

  /// Cancel assigned trip according to backend driver cancellation policy.
  Future<RideModel> cancelTrip(String rideId, {String? reason});

  /// Fetch driver gross recorded fares summary.
  Future<DriverEarningsModel> getEarnings();

  /// Fetch driver completed and assigned trip history.
  Future<List<RideModel>> getTripHistory({int limit = 20, int skip = 0});
}

/// Production implementation communicating with ABU Ride backend.
class DriverRepository implements IDriverRepository {
  final ApiClient apiClient;

  DriverRepository({required this.apiClient});

  @override
  Future<DriverProfileModel> getDriverProfile() async {
    final response =
        await apiClient.get(ApiConstants.driverProfile, requiresAuth: true);
    if (response is Map<String, dynamic> &&
        response['driver_profile'] != null) {
      return DriverProfileModel.fromJson(
        response['driver_profile'] as Map<String, dynamic>,
      );
    }
    throw const ApiException(
      message: 'Malformed driver profile response from server.',
      code: 'MALFORMED_RESPONSE',
      statusCode: 500,
    );
  }

  @override
  Future<bool> setAvailability(bool isAvailable) async {
    final response = await apiClient.post(
      ApiConstants.driverAvailability,
      body: {'is_available': isAvailable},
      requiresAuth: true,
    );
    if (response is Map<String, dynamic> && response['is_available'] != null) {
      return response['is_available'] as bool;
    }
    return isAvailable;
  }

  @override
  Future<List<RideModel>> getAvailableOffers() async {
    final response =
        await apiClient.get(ApiConstants.availableOffers, requiresAuth: true);
    if (response is Map<String, dynamic> &&
        response['available_offers'] is List) {
      final list = response['available_offers'] as List;
      return list
          .whereType<Map<String, dynamic>>()
          .map((item) => RideModel.fromJson(item))
          .toList();
    }
    return <RideModel>[];
  }

  @override
  Future<RideModel> acceptRide(String rideId) async {
    final response = await apiClient.post(
      ApiConstants.acceptRide(rideId),
      body: {},
      requiresAuth: true,
    );
    if (response is Map<String, dynamic> && response['ride'] != null) {
      return RideModel.fromJson(response['ride'] as Map<String, dynamic>);
    }
    throw const ApiException(
      message: 'Malformed accept ride response.',
      code: 'MALFORMED_RESPONSE',
      statusCode: 500,
    );
  }

  @override
  Future<RideModel> reportArrival(
    String rideId, {
    required double latitude,
    required double longitude,
    DateTime? timestamp,
  }) async {
    final body = <String, dynamic>{
      'latitude': latitude,
      'longitude': longitude,
      if (timestamp != null) 'timestamp': timestamp.toUtc().toIso8601String(),
    };

    final response = await apiClient.post(
      ApiConstants.arriveRide(rideId),
      body: body,
      requiresAuth: true,
    );
    if (response is Map<String, dynamic> && response['ride'] != null) {
      return RideModel.fromJson(response['ride'] as Map<String, dynamic>);
    }
    throw const ApiException(
      message: 'Malformed arrival response.',
      code: 'MALFORMED_RESPONSE',
      statusCode: 500,
    );
  }

  @override
  Future<void> updateDriverLocation({
    required double latitude,
    required double longitude,
    double? heading,
    double? speed,
    DateTime? timestamp,
  }) async {
    final body = <String, dynamic>{
      'latitude': latitude,
      'longitude': longitude,
      if (heading != null) 'heading': heading,
      if (speed != null) 'speed': speed,
      if (timestamp != null) 'timestamp': timestamp.toUtc().toIso8601String(),
    };

    await apiClient.post(
      ApiConstants.driverLocation,
      body: body,
      requiresAuth: true,
    );
  }

  @override
  Future<DriverNavigationRoute> getNavigationRoute({
    required String rideId,
    required double latitude,
    required double longitude,
  }) async {
    final response = await apiClient.post(
      ApiConstants.driverNavigationRoute(rideId),
      body: {'latitude': latitude, 'longitude': longitude},
      requiresAuth: true,
    );
    if (response is Map<String, dynamic>) {
      return DriverNavigationRoute.fromJson(response);
    }
    throw const FormatException('Malformed driver road-route response.');
  }

  @override
  Future<RideModel> startTrip(String rideId) async {
    final response = await apiClient.post(
      ApiConstants.startTrip(rideId),
      body: {},
      requiresAuth: true,
    );
    if (response is Map<String, dynamic> && response['ride'] != null) {
      return RideModel.fromJson(response['ride'] as Map<String, dynamic>);
    }
    throw const ApiException(
      message: 'Malformed start trip response.',
      code: 'MALFORMED_RESPONSE',
      statusCode: 500,
    );
  }

  @override
  Future<RideModel> completeTrip(String rideId) async {
    final response = await apiClient.post(
      ApiConstants.completeTrip(rideId),
      body: {},
      requiresAuth: true,
    );
    if (response is Map<String, dynamic> && response['ride'] != null) {
      return RideModel.fromJson(response['ride'] as Map<String, dynamic>);
    }
    throw const ApiException(
      message: 'Malformed complete trip response.',
      code: 'MALFORMED_RESPONSE',
      statusCode: 500,
    );
  }

  @override
  Future<RideModel> cancelTrip(String rideId, {String? reason}) async {
    final response = await apiClient.post(
      ApiConstants.cancelRide(rideId),
      body: {
        'reason': reason ?? 'Cancelled by driver',
      },
      requiresAuth: true,
    );
    if (response is Map<String, dynamic> && response['ride'] != null) {
      return RideModel.fromJson(response['ride'] as Map<String, dynamic>);
    }
    throw const ApiException(
      message: 'Malformed cancel trip response.',
      code: 'MALFORMED_RESPONSE',
      statusCode: 500,
    );
  }

  @override
  Future<DriverEarningsModel> getEarnings() async {
    final response = await apiClient.get(
      ApiConstants.driverEarnings,
      requiresAuth: true,
    );
    if (response is Map<String, dynamic>) {
      return DriverEarningsModel.fromJson(response);
    }
    throw const ApiException(
      message: 'Malformed driver earnings response.',
      code: 'MALFORMED_RESPONSE',
      statusCode: 500,
    );
  }

  @override
  Future<List<RideModel>> getTripHistory({int limit = 20, int skip = 0}) async {
    final response = await apiClient.get(
      '${ApiConstants.rideHistory}?role=DRIVER&limit=$limit&skip=$skip',
      requiresAuth: true,
    );
    if (response is Map<String, dynamic> && response['rides'] is List) {
      final list = response['rides'] as List;
      return list
          .whereType<Map<String, dynamic>>()
          .map((item) => RideModel.fromJson(item))
          .toList();
    }
    return <RideModel>[];
  }
}
