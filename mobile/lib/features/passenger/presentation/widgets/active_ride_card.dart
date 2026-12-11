import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/phone_dialer.dart';
import '../../../../data/models/active_ride_model.dart';
import '../../../../shared/widgets/abu_button.dart';
import '../../../../shared/widgets/cancellation_dialog.dart';
import '../../../../shared/widgets/status_badge.dart';
import 'passenger_ride_map.dart';

/// Active trip dashboard card presenting live ride progress, route summary,
/// driver info, one-tap ride code clipboard copying, and cancellation control.
class ActiveRideCard extends StatelessWidget {
  final RideModel activeRide;
  final bool isCancelling;
  final Function onCancelRequested;
  final bool showMap;

  const ActiveRideCard({
    super.key,
    required this.activeRide,
    required this.isCancelling,
    required this.onCancelRequested,
    this.showMap = true,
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

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        side: BorderSide(color: primaryColor, width: 1.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppTheme.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top Bar: Ride Identifier, Copy Action, and Status Pill
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Icon(
                        Icons.directions_car,
                        color: primaryColor,
                        size: 20,
                      ),
                      const SizedBox(width: AppTheme.space8),
                      Flexible(
                        child: Text(
                          activeRide.rideCode != null
                              ? 'Active Ride ($rideCode)'
                              : 'Active Trip ($rideCode)',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            height: 20 / 14,
                            color: primaryColor,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppTheme.space4),
                      Semantics(
                        label: 'Copy ride code $rideCode to clipboard',
                        button: true,
                        child: IconButton(
                          icon: const Icon(Icons.copy, size: 18),
                          color: colorScheme.onSurfaceVariant,
                          tooltip: 'Copy Ride Code',
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: rideCode));
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Copied ride code: $rideCode'),
                                duration: const Duration(seconds: 2),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                StatusBadge.rideStatus(activeRide.status),
              ],
            ),
            const Divider(height: AppTheme.space16),

            // Live Status Progression Timeline
            _buildStatusTimeline(context),

            if (showMap) ...[
              const SizedBox(height: AppTheme.space12),
              // Live Tracking Map (Displays pickup, destination, and live driver marker)
              PassengerRideMap(activeRide: activeRide),
              const Divider(height: AppTheme.space16),
            ] else ...[
              const Divider(height: AppTheme.space16),
            ],

            // Wayfinding Route Summary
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
                      fontWeight: FontWeight.w500,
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
                      fontWeight: FontWeight.w500,
                      height: 18 / 13,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.space12),

            // Fare and Vehicle Category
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
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: AppTheme.space8,
                    runSpacing: AppTheme.space4,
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
                      if (activeRide.driverId != null ||
                          activeRide.driverInfo != null)
                        Text(
                          'Driver: ${activeRide.driverName}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            height: 16 / 12,
                            color: primaryColor,
                          ),
                        ),
                    ],
                  ),
                  if (activeRide.vehiclePlate.isNotEmpty) ...[
                    const SizedBox(height: AppTheme.space4),
                    Text(
                      'Vehicle Plate: ${activeRide.vehiclePlate}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (activeRide.notes != null &&
                      activeRide.notes!.trim().isNotEmpty) ...[
                    const SizedBox(height: AppTheme.space4),
                    Text(
                      'Note: "${activeRide.notes!.trim()}"',
                      style: TextStyle(
                        fontSize: 11,
                        fontStyle: FontStyle.italic,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (activeRide.pickup.pickupInstructions != null &&
                      activeRide.pickup.pickupInstructions!.trim().isNotEmpty &&
                      activeRide.pickup.pickupInstructions !=
                          activeRide.notes) ...[
                    const SizedBox(height: AppTheme.space4),
                    Text(
                      'Pickup Note: "${activeRide.pickup.pickupInstructions!.trim()}"',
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

            // Driver Direct Contact Action (Disclosed only during active assigned ride states)
            if ((activeRide.isDriverAssigned ||
                    activeRide.isDriverArrived ||
                    activeRide.isInProgress) &&
                activeRide.driverPhone != null &&
                activeRide.driverPhone!.isNotEmpty) ...[
              const SizedBox(height: AppTheme.space12),
              AbuButton.outlined(
                label: 'Call Driver (${activeRide.driverPhone})',
                icon: Icons.phone,
                onPressed: () async {
                  final res = await PhoneDialer.dial(
                    activeRide.driverPhone,
                    recipientLabel: 'Driver',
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

            // Backend-Permitted Cancellation Action
            if (activeRide.canBeCancelledByPassenger) ...[
              const SizedBox(height: AppTheme.space16),
              AbuButton.danger(
                label: 'Cancel Ride',
                icon: Icons.cancel_outlined,
                isLoading: isCancelling,
                onPressed: () => _confirmCancellation(context),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildStatusTimeline(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryColor = Theme.of(context).colorScheme.primary;
    final mutedColor =
        isDark ? AppTheme.darkTextSecondary : AppTheme.textSecondary;
    final dividerColor = isDark ? AppTheme.darkBorder : AppTheme.neutralBorder;

    final stages = [
      'Requested',
      'Assigned',
      'Arrived',
      'In Progress',
    ];

    int activeIndex;
    switch (activeRide.status.toUpperCase()) {
      case 'REQUESTING':
      case 'REQUESTED':
      case 'PENDING':
        activeIndex = 0;
        break;
      case 'DRIVER_ASSIGNED':
      case 'ACCEPTED':
      case 'ASSIGNED':
        activeIndex = 1;
        break;
      case 'DRIVER_ARRIVED':
      case 'ARRIVED':
        activeIndex = 2;
        break;
      case 'TRIP_IN_PROGRESS':
      case 'IN_PROGRESS':
        activeIndex = 3;
        break;
      case 'COMPLETED':
        activeIndex = 4;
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

  Future<void> _confirmCancellation(BuildContext context) async {
    final reason =
        await CancellationReasonDialog.show(context, isDriver: false);
    if (reason != null && context.mounted) {
      if (onCancelRequested is void Function(String?)) {
        (onCancelRequested as void Function(String?))(reason);
      } else if (onCancelRequested is void Function([String?])) {
        (onCancelRequested as void Function([String?]))(reason);
      } else if (onCancelRequested is VoidCallback) {
        (onCancelRequested as VoidCallback)();
      } else {
        (onCancelRequested as dynamic)();
      }
    }
  }
}
