import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../data/models/active_ride_model.dart';
import '../../../../shared/widgets/abu_button.dart';
import '../../../../shared/widgets/error_banner.dart';
import '../../../../shared/widgets/loading_indicator.dart';
import '../../driver_provider.dart';

/// Live dispatch offers queue presenting requesting passenger rides in the driver's
/// authorized campus zones and approved vehicle category with 1-tap atomic acceptance.
class DriverOffersQueue extends StatelessWidget {
  final DriverProvider driverProvider;

  const DriverOffersQueue({
    super.key,
    required this.driverProvider,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final isOnline = driverProvider.isOnline;
    final offers = driverProvider.availableOffers;
    final isLoading = driverProvider.isLoadingOffers;
    final error = driverProvider.offersError;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Section Header
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Icon(
                  Icons.radar,
                  size: 20,
                  color: isDark ? AppTheme.darkPrimary : AppTheme.abuGreen,
                ),
                const SizedBox(width: AppTheme.space8),
                Text(
                  isOnline
                      ? 'Dispatch Queue (${offers.length})'
                      : 'Dispatch Queue (Offline)',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    height: 20 / 15,
                    color: colorScheme.onSurface,
                  ),
                ),
              ],
            ),
            if (isOnline)
              IconButton(
                icon: const Icon(Icons.refresh, size: 20),
                tooltip: 'Refresh offers',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: isLoading
                    ? null
                    : () => driverProvider.loadAvailableOffers(),
              ),
          ],
        ),
        const SizedBox(height: AppTheme.space8),

        if (error != null) ...[
          ErrorBanner(
            message: error,
            onDismiss: () => driverProvider.loadAvailableOffers(),
          ),
          const SizedBox(height: AppTheme.space8),
        ],

        if (!isOnline) ...[
          _buildOfflineNotice(context),
        ] else if (isLoading && offers.isEmpty) ...[
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppTheme.space24),
            child: LoadingIndicator(
              message: 'Scanning for campus trip requests...',
            ),
          ),
        ] else if (offers.isEmpty) ...[
          _buildEmptyOffersNotice(context),
        ] else ...[
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: offers.length,
            separatorBuilder: (_, __) =>
                const SizedBox(height: AppTheme.space12),
            itemBuilder: (context, index) {
              return _buildOfferCard(context, offers[index]);
            },
          ),
        ],
      ],
    );
  }

  Widget _buildOfflineNotice(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        side: BorderSide(
          color: isDark ? AppTheme.darkBorder : AppTheme.neutralBorder,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppTheme.space16),
        child: Column(
          children: [
            Icon(
              Icons.power_off,
              size: 32,
              color:
                  isDark ? AppTheme.darkTextSecondary : AppTheme.textSecondary,
            ),
            const SizedBox(height: AppTheme.space8),
            Text(
              'You are currently offline',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: AppTheme.space4),
            Text(
              'Turn on availability above to view and accept pending ride requests.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyOffersNotice(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        side: BorderSide(
          color: isDark ? AppTheme.darkBorder : AppTheme.neutralBorder,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppTheme.space20),
        child: Column(
          children: [
            Icon(
              Icons.hourglass_empty,
              size: 32,
              color: isDark ? AppTheme.darkPrimary : AppTheme.abuGreen,
            ),
            const SizedBox(height: AppTheme.space8),
            Text(
              'No pending trip requests right now',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: AppTheme.space4),
            Text(
              'Stay online. New passenger ride requests in your authorized zone will appear here automatically.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOfferCard(BuildContext context, RideModel offer) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final primaryColor = colorScheme.primary;

    final distM = offer.distanceMeters ?? 0;
    final durS = offer.durationSeconds ?? 0;
    final formattedDist =
        distM >= 1000 ? '${(distM / 1000).toStringAsFixed(1)} km' : '$distM m';
    final formattedDur = '${(durS / 60).ceil()} min';

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        side: BorderSide(
          color: isDark ? AppTheme.darkBorder : AppTheme.neutralBorder,
          width: 1.0,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppTheme.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header: Category and Fare
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(
                      offer.vehicleCategory == 'CAR'
                          ? Icons.directions_car
                          : Icons.electric_rickshaw,
                      size: 18,
                      color: primaryColor,
                    ),
                    const SizedBox(width: AppTheme.space8),
                    Text(
                      offer.vehicleCategory,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: primaryColor,
                      ),
                    ),
                  ],
                ),
                Text(
                  '₦${offer.fareAmount.toStringAsFixed(0)}',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    height: 24 / 18,
                    color: colorScheme.onSurface,
                  ),
                ),
              ],
            ),
            const Divider(height: AppTheme.space16),

            // Route: Pickup -> Destination
            Row(
              children: [
                Icon(
                  Icons.trip_origin,
                  size: 14,
                  color: primaryColor,
                ),
                const SizedBox(width: AppTheme.space8),
                Expanded(
                  child: Text(
                    offer.pickup.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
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
                  size: 14,
                  color:
                      isDark ? AppTheme.darkStatusError : AppTheme.statusError,
                ),
                const SizedBox(width: AppTheme.space8),
                Expanded(
                  child: Text(
                    offer.destination.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.space8),

            // Route metrics: Distance and Duration
            Row(
              children: [
                Icon(
                  Icons.straighten,
                  size: 14,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: AppTheme.space4),
                Text(
                  formattedDist,
                  style: TextStyle(
                    fontSize: 11,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: AppTheme.space16),
                Icon(
                  Icons.access_time,
                  size: 14,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: AppTheme.space4),
                Text(
                  formattedDur,
                  style: TextStyle(
                    fontSize: 11,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.space12),

            // Accept CTA (>= 48dp)
            AbuButton(
              label: 'Accept Ride',
              icon: Icons.check,
              isLoading: driverProvider.isPerformingTripAction,
              onPressed: () {
                driverProvider.acceptRide(offer.id);
              },
            ),
          ],
        ),
      ),
    );
  }
}
