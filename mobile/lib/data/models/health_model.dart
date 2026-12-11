/// System health diagnostics response matching OpenAPI 3.1.0 `HealthResponse`.
class HealthModel {
  final String service;
  final String status;
  final String version;
  final DateTime? timestamp;
  final bool isDatabaseConnected;

  const HealthModel({
    required this.service,
    required this.status,
    required this.version,
    this.timestamp,
    required this.isDatabaseConnected,
  });

  bool get isHealthy =>
      status.toLowerCase() == 'healthy' && isDatabaseConnected;

  factory HealthModel.fromJson(Map<String, dynamic> json) {
    DateTime? parsedTimestamp;
    if (json['timestamp'] != null) {
      try {
        parsedTimestamp = DateTime.parse(json['timestamp'] as String);
      } catch (_) {}
    }

    final components = json['components'] as Map<String, dynamic>? ?? {};
    final dbComponent = components['database'] as Map<String, dynamic>? ?? {};
    final dbStatus = dbComponent['status'] as String? ?? '';

    return HealthModel(
      service: json['service'] as String? ?? 'ABU Ride API',
      status: json['status'] as String? ?? 'unknown',
      version: json['version'] as String? ?? '',
      timestamp: parsedTimestamp,
      isDatabaseConnected: dbStatus.toLowerCase() == 'connected',
    );
  }
}
