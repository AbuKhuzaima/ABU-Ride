import '../../core/constants/api_constants.dart';
import '../../core/network/api_client.dart';
import '../models/landmark_model.dart';

abstract class ILandmarkRepository {
  Future<List<LandmarkModel>> getLandmarks({
    String? campus,
    String isActive = 'true',
    String? searchQuery,
  });
  Future<LandmarkModel> getLandmark(String identifier);
}

class LandmarkRepository implements ILandmarkRepository {
  final ApiClient apiClient;

  LandmarkRepository({required this.apiClient});

  @override
  Future<List<LandmarkModel>> getLandmarks({
    String? campus,
    String isActive = 'true',
    String? searchQuery,
  }) async {
    final queryParams = <String, dynamic>{
      'is_active': isActive,
    };
    if (campus != null && campus.isNotEmpty) {
      queryParams['campus'] = campus.toUpperCase();
    }
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      queryParams['q'] = searchQuery.trim();
    }

    final response = await apiClient.get(
      ApiConstants.landmarks,
      queryParams: queryParams,
      requiresAuth: false,
    );

    if (response is Map<String, dynamic>) {
      final parsed = LandmarkListResponse.fromJson(response);
      return parsed.landmarks;
    }
    return <LandmarkModel>[];
  }

  @override
  Future<LandmarkModel> getLandmark(String identifier) async {
    final response = await apiClient.get(
      ApiConstants.landmarkDetails(identifier.trim()),
      requiresAuth: false,
    );

    if (response is Map<String, dynamic> && response['landmark'] != null) {
      return LandmarkModel.fromJson(
        response['landmark'] as Map<String, dynamic>,
      );
    }
    throw const FormatException('Invalid landmark response from server.');
  }
}
