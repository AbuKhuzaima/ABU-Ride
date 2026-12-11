import 'package:flutter/material.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../data/models/driver_earnings_model.dart';
import '../../driver_provider.dart';

/// Driver summary card displaying gross recorded fares, trip counts,
/// and passenger rating aggregates.
/// Strictly labeled as "Gross Recorded Fares" with transparent non-commission notice.
class DriverEarningsCard extends StatelessWidget {
  final DriverProvider driverProvider;

  const DriverEarningsCard({
    super.key,
    required this.driverProvider,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.neutralBorder;

    final earnings = driverProvider.earnings;
    final isLoading = driverProvider.isLoadingEarnings;
    final error = driverProvider.earningsError;

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        side: BorderSide(color: borderColor, width: 1.0),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppTheme.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header Row: Title & Refresh Button
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.account_balance_wallet_outlined,
                      size: 20,
                      color: isDark ? AppTheme.darkPrimary : AppTheme.abuGreen,
                    ),
                    const SizedBox(width: AppTheme.space8),
                    Text(
                      earnings?.label ?? 'Gross Recorded Fares',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        height: 20 / 14,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ],
                ),
                Semantics(
                  button: true,
                  label: 'Refresh gross recorded fares',
                  child: IconButton(
                    icon: isLoading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh, size: 20),
                    tooltip: 'Refresh Fares',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed:
                        isLoading ? null : () => driverProvider.loadEarnings(),
                  ),
                ),
              ],
            ),
            const Divider(height: AppTheme.space16),

            if (isLoading && earnings == null) ...[
              const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: AppTheme.space16),
                  child: Text(
                    'Loading recorded fare summary...',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ),
            ] else if (error != null && earnings == null) ...[
              Row(
                children: [
                  Icon(Icons.info_outline,
                      size: 16,
                      color: isDark
                          ? AppTheme.darkStatusError
                          : AppTheme.statusError),
                  const SizedBox(width: AppTheme.space8),
                  Expanded(
                    child: Text(
                      error,
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark
                            ? AppTheme.darkStatusError
                            : AppTheme.statusError,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => driverProvider.loadEarnings(),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ] else if (earnings != null) ...[
              _buildEarningsContent(context, earnings, isDark, colorScheme),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildEarningsContent(
    BuildContext context,
    DriverEarningsModel earnings,
    bool isDark,
    ColorScheme colorScheme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Total Fares Big Counter
        Container(
          padding: const EdgeInsets.all(AppTheme.space12),
          decoration: BoxDecoration(
            color: isDark
                ? AppTheme.darkSurfaceVariant
                : AppTheme.neutralSurfaceVariant,
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Total Recorded Gross Fares',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '₦${earnings.totalGrossFares.toStringAsFixed(0)}',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: isDark ? AppTheme.darkPrimary : AppTheme.abuGreenDark,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppTheme.space12),

        // 3-Metric Metric Row: Today Fares, Today Trips, All-Time Trips
        Row(
          children: [
            Expanded(
              child: _buildMetricTile(
                title: 'Today',
                value: '₦${earnings.todayGrossFares.toStringAsFixed(0)}',
                subtitle: '${earnings.todayCompletedTrips} trips',
                colorScheme: colorScheme,
                isDark: isDark,
              ),
            ),
            const SizedBox(width: AppTheme.space8),
            Expanded(
              child: _buildMetricTile(
                title: 'All-Time Trips',
                value: '${earnings.totalCompletedTrips}',
                subtitle: 'Completed',
                colorScheme: colorScheme,
                isDark: isDark,
              ),
            ),
            const SizedBox(width: AppTheme.space8),
            Expanded(
              child: _buildMetricTile(
                title: 'Driver Rating',
                value: earnings.ratingAverage != null
                    ? '${earnings.ratingAverage!.toStringAsFixed(1)} ★'
                    : '—',
                subtitle: earnings.ratingCount > 0
                    ? '${earnings.ratingCount} reviews'
                    : 'No reviews',
                valueColor: AppTheme.abuGold,
                colorScheme: colorScheme,
                isDark: isDark,
              ),
            ),
          ],
        ),

        const SizedBox(height: AppTheme.space12),

        // Compliance Notice Footer
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.info_outline,
              size: 14,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                earnings.notice.isNotEmpty
                    ? earnings.notice
                    : 'Gross transit fares recorded. ABU Ride operates without commission deductions or automated payment processing.',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w400,
                  height: 14 / 10,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildMetricTile({
    required String title,
    required String value,
    required String subtitle,
    required ColorScheme colorScheme,
    required bool isDark,
    Color? valueColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.space8,
        vertical: AppTheme.space8,
      ),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        border: Border.all(
          color: isDark ? AppTheme.darkBorder : AppTheme.neutralBorder,
          width: 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w500,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: valueColor ?? colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w400,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
