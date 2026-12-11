/// Driver gross recorded fares and completed trip aggregate summary model.
class DriverEarningsModel {
  final String driverId;
  final int totalCompletedTrips;
  final double totalGrossFares;
  final int todayCompletedTrips;
  final double todayGrossFares;
  final String currency;
  final String label;
  final double? ratingAverage;
  final int ratingCount;
  final String notice;

  const DriverEarningsModel({
    required this.driverId,
    required this.totalCompletedTrips,
    required this.totalGrossFares,
    required this.todayCompletedTrips,
    required this.todayGrossFares,
    this.currency = 'NGN',
    this.label = 'Gross Recorded Fares',
    this.ratingAverage,
    this.ratingCount = 0,
    this.notice = '',
  });

  factory DriverEarningsModel.fromJson(Map<String, dynamic> json) {
    return DriverEarningsModel(
      driverId: json['driver_id'] as String? ?? '',
      totalCompletedTrips:
          (json['total_completed_trips'] as num?)?.toInt() ?? 0,
      totalGrossFares: (json['total_gross_fares'] as num?)?.toDouble() ?? 0.0,
      todayCompletedTrips:
          (json['today_completed_trips'] as num?)?.toInt() ?? 0,
      todayGrossFares: (json['today_gross_fares'] as num?)?.toDouble() ?? 0.0,
      currency: json['currency'] as String? ?? 'NGN',
      label: json['label'] as String? ?? 'Gross Recorded Fares',
      ratingAverage: (json['rating_average'] as num?)?.toDouble(),
      ratingCount: (json['rating_count'] as num?)?.toInt() ?? 0,
      notice: json['notice'] as String? ?? '',
    );
  }
}
