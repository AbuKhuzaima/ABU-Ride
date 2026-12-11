/// Campus landmark model representing ABU landmarks for pickup/destination selection.
/// Conforms to OpenAPI 3.1.0 Landmark schema and backend `sanitize_landmark`.
class LandmarkModel {
  final String id;
  final String code;
  final String name;
  final String campus; // 'SAMARU' or 'KONGO'
  final double longitude;
  final double latitude;
  final String? category;
  final List<String> aliases;
  final String? description;
  final bool isActive;
  final bool isDevelopmentPlaceholder;

  const LandmarkModel({
    required this.id,
    required this.code,
    required this.name,
    required this.campus,
    required this.longitude,
    required this.latitude,
    this.category,
    this.aliases = const [],
    this.description,
    this.isActive = true,
    this.isDevelopmentPlaceholder = false,
  });

  bool get isSamaru => campus.toUpperCase() == 'SAMARU';
  bool get isKongo => campus.toUpperCase() == 'KONGO';

  factory LandmarkModel.fromJson(Map<String, dynamic> json) {
    double lng = 0.0;
    double lat = 0.0;

    // Check location.coordinates: [longitude, latitude]
    final location = json['location'];
    if (location is Map<String, dynamic>) {
      final rawCoords = location['coordinates'];
      if (rawCoords is List && rawCoords.length >= 2) {
        if (rawCoords[0] is num) lng = (rawCoords[0] as num).toDouble();
        if (rawCoords[1] is num) lat = (rawCoords[1] as num).toDouble();
      }
    } else if (json['coordinates'] is List &&
        (json['coordinates'] as List).length >= 2) {
      final rawCoords = json['coordinates'] as List;
      if (rawCoords[0] is num) lng = (rawCoords[0] as num).toDouble();
      if (rawCoords[1] is num) lat = (rawCoords[1] as num).toDouble();
    } else {
      if (json['longitude'] is num) {
        lng = (json['longitude'] as num).toDouble();
      }
      if (json['latitude'] is num) {
        lat = (json['latitude'] as num).toDouble();
      }
    }

    final rawAliases = json['aliases'];
    final List<String> parsedAliases = [];
    if (rawAliases is List) {
      for (final a in rawAliases) {
        if (a is String && a.trim().isNotEmpty) parsedAliases.add(a.trim());
      }
    }

    return LandmarkModel(
      id: json['id'] as String? ?? json['_id'] as String? ?? '',
      code: json['code'] as String? ?? '',
      name: json['name'] as String? ?? 'Unknown Landmark',
      campus: (json['campus'] as String? ?? 'SAMARU').toUpperCase(),
      longitude: lng,
      latitude: lat,
      category: json['category'] as String?,
      aliases: parsedAliases,
      description: json['description'] as String?,
      isActive: json['is_active'] as bool? ?? true,
      isDevelopmentPlaceholder:
          json['is_development_placeholder'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'code': code,
      'name': name,
      'campus': campus,
      'location': {
        'type': 'Point',
        'coordinates': [longitude, latitude],
      },
      if (category != null) 'category': category,
      if (aliases.isNotEmpty) 'aliases': aliases,
      if (description != null) 'description': description,
      'is_active': isActive,
      'is_development_placeholder': isDevelopmentPlaceholder,
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LandmarkModel &&
          runtimeType == other.runtimeType &&
          id == other.id;

  @override
  int get hashCode => id.hashCode;
}

/// Collection wrapper for GET /api/v1/landmarks response.
class LandmarkListResponse {
  final int count;
  final List<LandmarkModel> landmarks;

  const LandmarkListResponse({
    required this.count,
    required this.landmarks,
  });

  factory LandmarkListResponse.fromJson(Map<String, dynamic> json) {
    final rawList = json['landmarks'];
    final list = <LandmarkModel>[];
    if (rawList is List) {
      for (final item in rawList) {
        if (item is Map<String, dynamic>) {
          list.add(LandmarkModel.fromJson(item));
        }
      }
    }
    return LandmarkListResponse(
      count: json['count'] as int? ?? list.length,
      landmarks: list,
    );
  }
}
