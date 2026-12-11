import '../../core/constants/api_constants.dart';
import '../../core/network/api_client.dart';
import '../../core/storage/guest_storage_service.dart';
import '../models/active_ride_model.dart';

abstract class IRideRepository {
  Future<RideModel> bookRide({
    required String quoteId,
    required String idempotencyKey,
    String? notes,
    String? pickupInstructions,
    String? guestToken,
    String? passengerName,
    String? passengerPhone,
  });

  Future<RideModel> getRideDetails(
    String rideId, {
    String? guestToken,
  });

  Future<RideModel> cancelRide(
    String rideId, {
    String? reason,
    String? guestToken,
  });

  /// Fetch paginated ride history for passenger or driver.
  Future<List<RideModel>> getRideHistory({
    String? role,
    int limit = 20,
    int skip = 0,
    String? guestToken,
  });

  /// Submit 1-5 star rating and optional feedback for a completed ride.
  Future<Map<String, dynamic>> submitRating({
    required String rideId,
    required int stars,
    String? feedback,
  });
}

class RideRepository implements IRideRepository {
  final ApiClient apiClient;
  final IGuestStorageService? guestStorage;

  RideRepository({
    required this.apiClient,
    this.guestStorage,
  });

  @override
  Future<RideModel> bookRide({
    required String quoteId,
    required String idempotencyKey,
    String? notes,
    String? pickupInstructions,
    String? guestToken,
    String? passengerName,
    String? passengerPhone,
  }) async {
    final headers = <String, String>{
      ApiConstants.headerIdempotencyKey: idempotencyKey,
    };

    if (guestToken != null && guestToken.isNotEmpty) {
      headers[ApiConstants.headerGuestToken] = guestToken;
    }

    final body = <String, dynamic>{
      'quote_id': quoteId.trim(),
    };

    if (notes != null && notes.trim().isNotEmpty) {
      body['notes'] = notes.trim();
    }
    if (pickupInstructions != null && pickupInstructions.trim().isNotEmpty) {
      body['pickup_instructions'] = pickupInstructions.trim();
    }
    if (passengerName != null && passengerName.trim().isNotEmpty) {
      body['passenger_name'] = passengerName.trim();
    }
    if (passengerPhone != null && passengerPhone.trim().isNotEmpty) {
      body['passenger_phone'] = passengerPhone.trim();
    }
    if (guestToken != null && guestToken.isNotEmpty) {
      body['guest_booking_token'] = guestToken;
    }

    final response = await apiClient.post(
      ApiConstants.bookRide,
      body: body,
      headers: headers,
      requiresAuth: true,
    );

    if (response is Map<String, dynamic> && response['ride'] != null) {
      final ride = RideModel.fromJson(response['ride'] as Map<String, dynamic>);

      // Persist guest booking credentials if guest session
      if (guestToken != null && guestToken.isNotEmpty && guestStorage != null) {
        await guestStorage!.saveGuestBookingSession(
          rideId: ride.id,
          guestToken: guestToken,
          quoteId: quoteId,
        );
      }

      return ride;
    }

    throw const FormatException('Invalid ride booking response format.');
  }

  @override
  Future<RideModel> getRideDetails(
    String rideId, {
    String? guestToken,
  }) async {
    final headers = <String, String>{};
    if (guestToken != null && guestToken.isNotEmpty) {
      headers[ApiConstants.headerGuestToken] = guestToken;
    }

    final response = await apiClient.get(
      ApiConstants.rideDetails(rideId.trim()),
      headers: headers.isNotEmpty ? headers : null,
      requiresAuth: true,
    );

    if (response is Map<String, dynamic> && response['ride'] != null) {
      return RideModel.fromJson(response['ride'] as Map<String, dynamic>);
    }

    throw const FormatException('Invalid ride details response format.');
  }

  @override
  Future<RideModel> cancelRide(
    String rideId, {
    String? reason,
    String? guestToken,
  }) async {
    final headers = <String, String>{};
    if (guestToken != null && guestToken.isNotEmpty) {
      headers[ApiConstants.headerGuestToken] = guestToken;
    }

    final body = <String, dynamic>{};
    if (reason != null && reason.trim().isNotEmpty) {
      body['reason'] = reason.trim();
    }

    final response = await apiClient.post(
      ApiConstants.cancelRide(rideId.trim()),
      body: body.isNotEmpty ? body : null,
      headers: headers.isNotEmpty ? headers : null,
      requiresAuth: true,
    );

    if (response is Map<String, dynamic> && response['ride'] != null) {
      return RideModel.fromJson(response['ride'] as Map<String, dynamic>);
    }

    throw const FormatException('Invalid ride cancellation response format.');
  }

  @override
  Future<List<RideModel>> getRideHistory({
    String? role,
    int limit = 20,
    int skip = 0,
    String? guestToken,
  }) async {
    final headers = <String, String>{};
    if (guestToken != null && guestToken.isNotEmpty) {
      headers[ApiConstants.headerGuestToken] = guestToken;
    }

    final queryParams = <String, String>{
      'limit': limit.toString(),
      'skip': skip.toString(),
      if (role != null && role.isNotEmpty) 'role': role,
    };

    final queryString = queryParams.entries
        .map((e) => '${e.key}=${Uri.encodeComponent(e.value)}')
        .join('&');
    final endpoint = '${ApiConstants.rideHistory}?$queryString';

    final response = await apiClient.get(
      endpoint,
      headers: headers.isNotEmpty ? headers : null,
      requiresAuth: true,
    );

    if (response is Map<String, dynamic> && response['rides'] is List) {
      final list = response['rides'] as List;
      return list
          .whereType<Map<String, dynamic>>()
          .map((item) => RideModel.fromJson(item))
          .toList();
    }

    return [];
  }

  @override
  Future<Map<String, dynamic>> submitRating({
    required String rideId,
    required int stars,
    String? feedback,
  }) async {
    final body = <String, dynamic>{
      'stars': stars,
      if (feedback != null && feedback.trim().isNotEmpty)
        'feedback': feedback.trim(),
    };

    final response = await apiClient.post(
      ApiConstants.rideRating(rideId.trim()),
      body: body,
      requiresAuth: true,
    );

    if (response is Map<String, dynamic>) {
      return response;
    }

    throw const FormatException('Invalid rating response format.');
  }
}
