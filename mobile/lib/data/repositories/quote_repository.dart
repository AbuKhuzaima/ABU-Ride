import '../../core/constants/api_constants.dart';
import '../../core/network/api_client.dart';
import '../models/quote_model.dart';

abstract class IQuoteRepository {
  Future<QuoteResponseModel> requestQuote({
    String? pickupLandmarkId,
    String? destinationLandmarkId,
    Map<String, dynamic>? pickupLocation,
    Map<String, dynamic>? destinationLocation,
    required String vehicleCategory,
  });
  Future<QuoteModel> getQuote(String quoteId);
}

class QuoteRepository implements IQuoteRepository {
  final ApiClient apiClient;

  QuoteRepository({required this.apiClient});

  @override
  Future<QuoteResponseModel> requestQuote({
    String? pickupLandmarkId,
    String? destinationLandmarkId,
    Map<String, dynamic>? pickupLocation,
    Map<String, dynamic>? destinationLocation,
    required String vehicleCategory,
  }) async {
    final Map<String, dynamic> body = {
      'vehicle_category': vehicleCategory.trim().toUpperCase(),
    };

    if (pickupLocation != null) {
      body['pickup'] = pickupLocation;
    } else if (pickupLandmarkId != null) {
      body['pickup_landmark_id'] = pickupLandmarkId.trim();
    }

    if (destinationLocation != null) {
      body['destination'] = destinationLocation;
    } else if (destinationLandmarkId != null) {
      body['destination_landmark_id'] = destinationLandmarkId.trim();
    }

    final response = await apiClient.post(
      ApiConstants.quotes,
      body: body,
      requiresAuth: true,
    );

    if (response is Map<String, dynamic>) {
      return QuoteResponseModel.fromJson(response);
    }
    throw const FormatException('Invalid quote response format from server.');
  }

  @override
  Future<QuoteModel> getQuote(String quoteId) async {
    final response = await apiClient.get(
      ApiConstants.quoteDetails(quoteId.trim()),
      requiresAuth: true,
    );

    if (response is Map<String, dynamic> && response['quote'] != null) {
      return QuoteModel.fromJson(response['quote'] as Map<String, dynamic>);
    }
    throw const FormatException('Invalid quote details response format.');
  }
}
