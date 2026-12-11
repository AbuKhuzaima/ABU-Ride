import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/phone_dialer.dart';
import '../../../../data/models/active_ride_model.dart';
import '../../../../shared/widgets/abu_button.dart';
import '../../../../shared/widgets/cancellation_dialog.dart';
import '../../../../shared/widgets/error_banner.dart';
import '../../../../shared/widgets/status_badge.dart';
import '../../driver_provider.dart';

/// Active assigned trip card for the driver console, providing real-time trip status,
/// route landmarks, passenger details, and lifecycle state transition triggers:
/// Arrive -> Start Trip -> Complete Trip.
class DriverActiveTripCard extends StatelessWidget {
  final RideModel activeRide;
  final DriverProvider driverProvider;

  const DriverActiveTripCard({
    super.key,
    required this.activeRide,
    required this.driverProvider,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final primaryColor = colorScheme.primary;

    final rideCode = activeRide.rideCode ??
        (activeRide.id.length >= 8
            ? activeRide.id.substring(0, 8).toUpperCase()
            : activeRide.id.toUpperCase());

    final status = activeRide.status.toUpperCase();
    final isAssigned = status == 'DRIVER_ASSIGNED' || status == 'ACCEPTED';
    final isArrived = status == 'DRIVER_ARRIVED' || status == 'ARRIVED';
    final isInProgress =
        status == 'TRIP_IN_PROGRESS' || status == 'IN_PROGRESS';

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        side: BorderSide(
          color: isDark ? AppTheme.darkPrimary : AppTheme.abuGreen,
          width: 1.5,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppTheme.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top Bar: Ride Header and Status Pill
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Icon(
                        Icons.navigation_outlined,
                        color: primaryColor,
                        size: 20,
                      ),
                      const SizedBox(width: AppTheme.space8),
                      Expanded(
                        child: Text(
                          'Assigned Trip ($rideCode)',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            height: 20 / 14,
                            color: primaryColor,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppTheme.space8),
                StatusBadge.rideStatus(activeRide.status),
              ],
            ),
            const Divider(height: AppTheme.space16),

            // Driver Status Progression Timeline
            _buildDriverTimeline(context, status),
            const Divider(height: AppTheme.space16),

            // Route: Pickup & Destination
            Row(
              children: [
                Icon(
                  Icons.trip_origin,
                  size: 16,
                  color: primaryColor,
                ),
                const SizedBox(width: AppTheme.space8),
                Expanded(
                  child: Text(
                    'Pickup: ${activeRide.pickup.name}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 18 / 13,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.space8),
            Row(
              children: [
                Icon(
                  Icons.location_on,
                  size: 16,
                  color:
                      isDark ? AppTheme.darkStatusError : AppTheme.statusError,
                ),
                const SizedBox(width: AppTheme.space8),
                Expanded(
                  child: Text(
                    'Destination: ${activeRide.destination.name}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 18 / 13,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.space12),

            // Fare & Passenger Info Summary
            Container(
              padding: const EdgeInsets.all(AppTheme.space12),
              decoration: BoxDecoration(
                color: isDark
                    ? AppTheme.darkSurfaceVariant
                    : AppTheme.neutralSurfaceVariant,
                borderRadius: BorderRadius.circular(AppTheme.radiusSm),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Fare: ₦${activeRide.fareAmount.toStringAsFixed(0)} (${activeRide.vehicleCategory})',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          height: 18 / 13,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      Text(
                        activeRide.fareCurrency,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: AppTheme.space12),
                  // Passenger Details
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 16,
                        backgroundColor: primaryColor.withValues(alpha: 0.15),
                        child:
                            Icon(Icons.person, size: 18, color: primaryColor),
                      ),
                      const SizedBox(width: AppTheme.space8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              activeRide.passengerName,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: colorScheme.onSurface,
                              ),
                            ),
                            if (activeRide.passengerPhone != null &&
                                activeRide.passengerPhone!.isNotEmpty)
                              Text(
                                activeRide.passengerPhone!,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (activeRide.pickupInstructions != null &&
                      activeRide.pickupInstructions!.trim().isNotEmpty) ...[
                    const SizedBox(height: AppTheme.space8),
                    Container(
                      padding: const EdgeInsets.all(AppTheme.space8),
                      decoration: BoxDecoration(
                        color: isDark
                            ? AppTheme.darkSurface
                            : primaryColor.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.notes, size: 14, color: primaryColor),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Pickup Instructions: ${activeRide.pickupInstructions!.trim()}',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: colorScheme.onSurface,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (activeRide.notes != null &&
                      activeRide.notes!.trim().isNotEmpty &&
                      activeRide.notes != activeRide.pickupInstructions) ...[
                    const SizedBox(height: AppTheme.space8),
                    Text(
                      'Passenger Note: "${activeRide.notes!.trim()}"',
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

            // Call Passenger Action Button (Privacy fenced: only disclosed while trip is active)
            if (activeRide.passengerPhone != null &&
                activeRide.passengerPhone!.isNotEmpty) ...[
              const SizedBox(height: AppTheme.space12),
              AbuButton.outlined(
                label: 'Call Passenger (${activeRide.passengerPhone})',
                icon: Icons.phone,
                onPressed: () async {
                  final res = await PhoneDialer.dial(
                    activeRide.passengerPhone,
                    recipientLabel: 'Passenger',
                  );
                  if (!res.success &&
                      res.errorMessage != null &&
                      context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(res.errorMessage!),
                        backgroundColor: AppTheme.statusError,
                      ),
                    );
                  }
                },
              ),
            ],

            if (driverProvider.tripActionError != null) ...[
              const SizedBox(height: AppTheme.space12),
              ErrorBanner(
                message: driverProvider.tripActionError!,
                onDismiss: () => driverProvider.clearTripActionError(),
              ),
              // Proactive Calling Action for Geofence Obstructions
              if (driverProvider.arrivalFailureType ==
                      ArrivalFailureType.geofenceNotMet &&
                  activeRide.passengerPhone != null &&
                  activeRide.passengerPhone!.isNotEmpty) ...[
                const SizedBox(height: AppTheme.space8),
                AbuButton.outlined(
                  label: 'Call Passenger (${activeRide.passengerPhone})',
                  icon: Icons.phone_forwarded,
                  onPressed: () async {
                    final res = await PhoneDialer.dial(
                      activeRide.passengerPhone,
                      recipientLabel: 'Passenger',
                    );
                    if (!res.success &&
                        res.errorMessage != null &&
                        context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(res.errorMessage!),
                          backgroundColor: isDark
                              ? AppTheme.darkStatusError
                              : AppTheme.statusError,
                        ),
                      );
                    }
                  },
                ),
              ],
              if (driverProvider.arrivalFailureType ==
                      ArrivalFailureType.permissionDenied ||
                  driverProvider.tripActionError!.contains('App Settings') ||
                  driverProvider.tripActionError!.contains('permission')) ...[
                const SizedBox(height: AppTheme.space8),
                AbuButton.outlined(
                  label: 'Open App Settings',
                  icon: Icons.settings,
                  onPressed: () => driverProvider.openAppSettings(),
                ),
              ] else if (driverProvider.arrivalFailureType ==
                      ArrivalFailureType.servicesDisabled ||
                  driverProvider.tripActionError!.contains('device settings') ||
                  driverProvider.tripActionError!.contains('turned off')) ...[
                const SizedBox(height: AppTheme.space8),
                AbuButton.outlined(
                  label: 'Open Location Settings',
                  icon: Icons.location_on,
                  onPressed: () => driverProvider.openLocationSettings(),
                ),
              ],
            ],

            const SizedBox(height: AppTheme.space16),

            // Driver Operational Action Buttons (>= 48dp height)
            if (isAssigned) ...[
              AbuButton(
                label: driverProvider.isAcquiringLocation
                    ? 'Acquiring GPS Location...'
                    : 'Report Arrival at Pickup',
                icon: driverProvider.isAcquiringLocation
                    ? Icons.gps_fixed
                    : Icons.pin_drop,
                isLoading: driverProvider.isPerformingTripAction,
                onPressed: () {
                  driverProvider.reportArrival(activeRide.id);
                },
              ),
              if (kDebugMode) ...[
                const SizedBox(height: AppTheme.space8),
                AbuButton.outlined(
                  label: 'Simulate Arrival at Pickup (Dev)',
                  icon: Icons.bolt,
                  isLoading: driverProvider.isPerformingTripAction,
                  onPressed: () {
                    final lat = activeRide.pickup.latitude;
                    final lon = activeRide.pickup.longitude;
                    if (lat != null && lon != null) {
                      driverProvider.reportArrivalSimulated(
                        activeRide.id,
                        lat,
                        lon,
                      );
                    }
                  },
                ),
              ],
              const SizedBox(height: AppTheme.space8),
              AbuButton.danger(
                label: 'Cancel Assigned Trip',
                icon: Icons.cancel_outlined,
                isLoading: driverProvider.isPerformingTripAction,
                onPressed: () => _confirmCancel(context),
              ),
            ] else if (isArrived) ...[
              AbuButton(
                label: 'Start Trip (Passenger Onboard)',
                icon: Icons.play_arrow,
                isLoading: driverProvider.isPerformingTripAction,
                onPressed: () {
                  driverProvider.startTrip(activeRide.id);
                },
              ),
              const SizedBox(height: AppTheme.space8),
              AbuButton.danger(
                label: 'Cancel Trip',
                icon: Icons.cancel_outlined,
                isLoading: driverProvider.isPerformingTripAction,
                onPressed: () => _confirmCancel(context),
              ),
            ] else if (isInProgress) ...[
              AbuButton(
                label: 'Complete Trip',
                icon: Icons.check_circle,
                isLoading: driverProvider.isPerformingTripAction,
                onPressed: () {
                  driverProvider.completeTrip(activeRide.id);
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDriverTimeline(BuildContext context, String status) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryColor = Theme.of(context).colorScheme.primary;
    final mutedColor =
        isDark ? AppTheme.darkTextSecondary : AppTheme.textSecondary;
    final dividerColor = isDark ? AppTheme.darkBorder : AppTheme.neutralBorder;

    final stages = [
      'Assigned',
      'Arrived',
      'In Progress',
      'Complete',
    ];

    int activeIndex;
    switch (status) {
      case 'DRIVER_ASSIGNED':
      case 'ACCEPTED':
        activeIndex = 0;
        break;
      case 'DRIVER_ARRIVED':
      case 'ARRIVED':
        activeIndex = 1;
        break;
      case 'TRIP_IN_PROGRESS':
      case 'IN_PROGRESS':
        activeIndex = 2;
        break;
      case 'COMPLETED':
        activeIndex = 3;
        break;
      default:
        activeIndex = 0;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppTheme.space4),
      child: Row(
        children: List.generate(stages.length * 2 - 1, (index) {
          if (index.isOdd) {
            final stageBefore = index ~/ 2;
            final isConnectorActive = stageBefore < activeIndex;
            return Expanded(
              child: Container(
                height: 2,
                color: isConnectorActive ? primaryColor : dividerColor,
              ),
            );
          }

          final stageIndex = index ~/ 2;
          final isPast = stageIndex < activeIndex;
          final isCurrent = stageIndex == activeIndex;

          final dotBg = isPast || isCurrent
              ? primaryColor
              : (isDark ? AppTheme.darkSurfaceVariant : Colors.grey.shade300);
          final labelColor = isCurrent
              ? primaryColor
              : (isPast
                  ? (isDark ? AppTheme.darkTextPrimary : AppTheme.textPrimary)
                  : mutedColor);

          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: dotBg,
                  border: isCurrent
                      ? Border.all(
                          color: isDark ? Colors.white : AppTheme.abuGold,
                          width: 2,
                        )
                      : null,
                ),
                child: isPast
                    ? const Icon(
                        Icons.check,
                        size: 12,
                        color: Colors.white,
                      )
                    : (isCurrent
                        ? Container(
                            margin: const EdgeInsets.all(4),
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.white,
                            ),
                          )
                        : null),
              ),
              const SizedBox(height: 4),
              Text(
                stages[stageIndex],
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: isCurrent ? FontWeight.bold : FontWeight.w500,
                  color: labelColor,
                ),
              ),
            ],
          );
        }),
      ),
    );
  }

  Future<void> _confirmCancel(BuildContext context) async {
    final reason = await CancellationReasonDialog.show(context, isDriver: true);
    if (reason != null && context.mounted) {
      driverProvider.cancelTrip(activeRide.id, reason: reason);
    }
  }
}
