import 'package:flutter/material.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../data/models/active_ride_model.dart';
import '../../../../data/repositories/ride_repository.dart';
import '../../../../shared/widgets/abu_button.dart';
import '../../../../shared/widgets/status_badge.dart';
import 'rating_dialog.dart';

/// Modal bottom sheet presenting complete historical trip details,
/// including chronological timestamps, route information, fare breakdown,
/// counterpart identity, and passenger rating submission entry point.
class TripDetailSheet extends StatefulWidget {
  final RideModel ride;
  final bool isPassenger;
  final IRideRepository rideRepository;
  final VoidCallback? onRatingSubmitted;

  const TripDetailSheet({
    super.key,
    required this.ride,
    required this.isPassenger,
    required this.rideRepository,
    this.onRatingSubmitted,
  });

  static Future<void> show({
    required BuildContext context,
    required RideModel ride,
    required bool isPassenger,
    required IRideRepository rideRepository,
    VoidCallback? onRatingSubmitted,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => TripDetailSheet(
        ride: ride,
        isPassenger: isPassenger,
        rideRepository: rideRepository,
        onRatingSubmitted: onRatingSubmitted,
      ),
    );
  }

  @override
  State<TripDetailSheet> createState() => _TripDetailSheetState();
}

class _TripDetailSheetState extends State<TripDetailSheet> {
  late RideModel _currentRide;

  @override
  void initState() {
    super.initState();
    _currentRide = widget.ride;
  }

  Future<void> _openRatingDialog() async {
    final success = await RatingDialog.show(
      context: context,
      rideId: _currentRide.id,
      rideRepository: widget.rideRepository,
      driverName: _currentRide.driverName,
    );

    if (success == true && mounted) {
      widget.onRatingSubmitted?.call();
      // Fetch fresh ride record or update local model
      try {
        final updated =
            await widget.rideRepository.getRideDetails(_currentRide.id);
        if (mounted) {
          setState(() {
            _currentRide = updated;
          });
        }
      } catch (_) {
        if (mounted) {
          Navigator.of(context).pop();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.neutralBorder;

    final ride = _currentRide;
    final rideCode = ride.rideCode ??
        (ride.id.length >= 8
            ? ride.id.substring(0, 8).toUpperCase()
            : ride.id.toUpperCase());

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkSurface : Colors.white,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppTheme.radiusXl),
        ),
      ),
      child: Column(
        children: [
          // Drag handle
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 10, bottom: 6),
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? AppTheme.darkBorder : Colors.grey.shade300,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),

          // Header
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppTheme.space16,
              vertical: AppTheme.space8,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Trip $rideCode',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      Text(
                        '${ride.campus} Campus • ${ride.vehicleCategory}',
                        style: TextStyle(
                          fontSize: 12,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                StatusBadge.rideStatus(ride.status),
              ],
            ),
          ),
          const Divider(height: 1),

          // Scrollable Trip Details
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppTheme.space16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Fare & Pricing Summary
                  Card(
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                      side: BorderSide(color: borderColor),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(AppTheme.space12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Recorded Trip Fare',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '₦${ride.fare.toStringAsFixed(0)}',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  color: isDark
                                      ? AppTheme.darkPrimary
                                      : AppTheme.abuGreenDark,
                                ),
                              ),
                            ],
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppTheme.space8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? AppTheme.darkSurfaceVariant
                                  : AppTheme.neutralSurfaceVariant,
                              borderRadius:
                                  BorderRadius.circular(AppTheme.radiusSm),
                            ),
                            child: Text(
                              'Standard Campus Tariff',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w500,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: AppTheme.space16),

                  // Route Details
                  Card(
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                      side: BorderSide(color: borderColor),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(AppTheme.space12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(
                                Icons.trip_origin,
                                size: 18,
                                color: AppTheme.abuGreen,
                              ),
                              const SizedBox(width: AppTheme.space8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Pickup',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w500,
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                    Text(
                                      ride.pickup.name,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: colorScheme.onSurface,
                                      ),
                                    ),
                                    if (ride.pickupInstructions != null) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        ride.pickupInstructions!,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontStyle: FontStyle.italic,
                                          color: colorScheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                          Padding(
                            padding: const EdgeInsets.only(left: 8.0),
                            child: SizedBox(
                              height: 16,
                              child: VerticalDivider(
                                color: borderColor,
                                thickness: 1.5,
                              ),
                            ),
                          ),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.location_on,
                                size: 18,
                                color: isDark
                                    ? AppTheme.darkStatusError
                                    : AppTheme.statusError,
                              ),
                              const SizedBox(width: AppTheme.space8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Destination',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w500,
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                    Text(
                                      ride.destination.name,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: colorScheme.onSurface,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: AppTheme.space16),

                  // Counterpart & Operational Details
                  Card(
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                      side: BorderSide(color: borderColor),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(AppTheme.space12),
                      child: Column(
                        children: [
                          if (widget.isPassenger &&
                              ride.driverName.isNotEmpty) ...[
                            _buildInfoRow('Driver', ride.driverName,
                                Icons.person_outline, colorScheme),
                            if (ride.vehiclePlateNumber != null) ...[
                              const Divider(height: AppTheme.space12),
                              _buildInfoRow(
                                  'Plate Number',
                                  ride.vehiclePlateNumber!,
                                  Icons.pin_outlined,
                                  colorScheme),
                            ],
                          ] else if (!widget.isPassenger &&
                              ride.passengerName.isNotEmpty) ...[
                            _buildInfoRow('Passenger', ride.passengerName,
                                Icons.person_outline, colorScheme),
                          ],
                          if (ride.status == 'CANCELLED' &&
                              ride.cancellationReason != null) ...[
                            const Divider(height: AppTheme.space12),
                            _buildInfoRow(
                                'Cancellation Reason',
                                ride.cancellationReason!,
                                Icons.cancel_outlined,
                                colorScheme),
                          ],
                          if (ride.createdAt != null) ...[
                            const Divider(height: AppTheme.space12),
                            _buildInfoRow(
                              'Requested At',
                              _formatDate(ride.createdAt!),
                              Icons.schedule_outlined,
                              colorScheme,
                            ),
                          ],
                          if (ride.completedAt != null) ...[
                            const Divider(height: AppTheme.space12),
                            _buildInfoRow(
                              'Completed At',
                              _formatDate(ride.completedAt!),
                              Icons.check_circle_outline,
                              colorScheme,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: AppTheme.space16),

                  // Rating Information or Action
                  if (ride.hasRating) ...[
                    Card(
                      elevation: 0,
                      margin: EdgeInsets.zero,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                        side: BorderSide(
                          color: AppTheme.abuGold.withValues(alpha: 0.5),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(AppTheme.space12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  'Passenger Rating',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: colorScheme.onSurface,
                                  ),
                                ),
                                const Spacer(),
                                Row(
                                  children: List.generate(5, (idx) {
                                    final filled =
                                        idx < (ride.ratingStars ?? 0);
                                    return Icon(
                                      filled ? Icons.star : Icons.star_border,
                                      size: 16,
                                      color: filled
                                          ? AppTheme.abuGold
                                          : Colors.grey.shade400,
                                    );
                                  }),
                                ),
                              ],
                            ),
                            if (ride.ratingFeedback != null &&
                                ride.ratingFeedback!.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                '"${ride.ratingFeedback!}"',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontStyle: FontStyle.italic,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ] else if (widget.isPassenger &&
                      ride.status.toUpperCase() == 'COMPLETED') ...[
                    AbuButton(
                      label: 'Rate This Driver',
                      icon: Icons.star_outline,
                      onPressed: _openRatingDialog,
                    ),
                  ],

                  const SizedBox(height: AppTheme.space24),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoRow(
      String label, String value, IconData icon, ColorScheme colorScheme) {
    return Row(
      children: [
        Icon(icon, size: 16, color: colorScheme.onSurfaceVariant),
        const SizedBox(width: AppTheme.space8),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const Spacer(),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ],
    );
  }

  String _formatDate(DateTime dt) {
    final local = dt.toLocal();
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    return '$day/$month/${local.year} $hour:$minute';
  }
}
