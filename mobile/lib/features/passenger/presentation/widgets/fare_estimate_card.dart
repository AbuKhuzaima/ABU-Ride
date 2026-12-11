import 'package:flutter/material.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../data/models/quote_model.dart';

/// Dynamic fare summary card displaying route metrics, fare breakdown,
/// and reactive price lock countdown conforming to Flat 2.0 design tokens in Light & Dark modes.
class FareEstimateCard extends StatelessWidget {
  final QuoteModel quote;
  final int countdownSeconds;
  final VoidCallback onRefreshQuote;

  const FareEstimateCard({
    super.key,
    required this.quote,
    required this.countdownSeconds,
    required this.onRefreshQuote,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;

    final isExpired = countdownSeconds <= 0;
    final isUrgent = countdownSeconds > 0 && countdownSeconds <= 60;
    final minutes = countdownSeconds ~/ 60;
    final seconds = countdownSeconds % 60;
    final timeFormatted =
        '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';

    final containerBg = Theme.of(context).cardTheme.color ??
        (isDark ? AppTheme.darkSurface : Colors.white);
    final errorColor = isDark ? AppTheme.darkStatusError : AppTheme.statusError;
    final borderColor = isExpired
        ? errorColor
        : (isDark ? AppTheme.darkBorder : AppTheme.neutralBorder);
    final headerAccent = isDark ? AppTheme.darkPrimary : AppTheme.abuGreenDark;

    return Container(
      decoration: BoxDecoration(
        color: containerBg,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(
          color: borderColor,
          width: 1.0,
        ),
      ),
      padding: const EdgeInsets.all(AppTheme.space16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header: Category and Total Fare
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    quote.vehicleCategory == 'CAR'
                        ? Icons.directions_car
                        : Icons.electric_rickshaw,
                    color: headerAccent,
                    size: 24,
                  ),
                  const SizedBox(width: AppTheme.space8),
                  Text(
                    '${quote.vehicleCategory} Quote',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      height: 22 / 16,
                      color: headerAccent,
                    ),
                  ),
                ],
              ),
              Text(
                '₦${quote.totalFare.toStringAsFixed(0)}',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  height: 28 / 22,
                  color: colorScheme.onSurface,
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
                size: 16,
                color: colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: AppTheme.space4),
              Text(
                quote.formattedDistance,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                  height: 16 / 12,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: AppTheme.space16),
              Icon(
                Icons.access_time,
                size: 16,
                color: colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: AppTheme.space4),
              Text(
                quote.formattedDuration,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                  height: 16 / 12,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const Divider(height: AppTheme.space20),

          // Fare breakdown details
          _buildFareRow(context, 'Base Fare', quote.fareBreakdown.baseFare),
          _buildFareRow(
              context, 'Distance Fare', quote.fareBreakdown.distanceFare),
          _buildFareRow(
              context, 'Duration Fare', quote.fareBreakdown.durationFare),
          if (quote.fareBreakdown.minimumFare > quote.fareBreakdown.rawTotal)
            _buildFareRow(
              context,
              'Minimum Fare Floor',
              quote.fareBreakdown.minimumFare,
            ),

          const Divider(height: AppTheme.space16),

          // Price Lock Countdown Banner
          _buildCountdownBanner(
            context: context,
            isExpired: isExpired,
            isUrgent: isUrgent,
            timeFormatted: timeFormatted,
          ),
        ],
      ),
    );
  }

  Widget _buildCountdownBanner({
    required BuildContext context,
    required bool isExpired,
    required bool isUrgent,
    required String timeFormatted,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    Color containerBg;
    Color textColor;
    IconData icon;
    String statusText;

    if (isExpired) {
      containerBg =
          isDark ? AppTheme.darkStatusErrorContainer : const Color(0xFFFEE2E2);
      textColor =
          isDark ? AppTheme.darkStatusErrorText : AppTheme.statusErrorText;
      icon = Icons.timer_off_outlined;
      statusText = 'Quote expired. Refresh to update fare.';
    } else if (isUrgent) {
      containerBg = isDark
          ? AppTheme.darkStatusWarningContainer
          : const Color(0xFFFEF3C7);
      textColor =
          isDark ? AppTheme.darkStatusWarning : AppTheme.statusWarningText;
      icon = Icons.alarm;
      statusText = 'Price lock expiring: $timeFormatted';
    } else {
      containerBg = isDark
          ? AppTheme.darkStatusSuccessContainer
          : const Color(0xFFE8F5E9);
      textColor = isDark ? AppTheme.darkStatusSuccess : AppTheme.abuGreenDark;
      icon = Icons.lock_clock;
      statusText = 'Price locked for: $timeFormatted';
    }

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.space12,
        vertical: AppTheme.space8,
      ),
      decoration: BoxDecoration(
        color: containerBg,
        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              children: [
                Icon(icon, size: 16, color: textColor),
                const SizedBox(width: AppTheme.space8),
                Expanded(
                  child: Text(
                    statusText,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      height: 16 / 12,
                      color: textColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (isExpired)
            Semantics(
              label: 'Refresh expired fare quote',
              button: true,
              child: OutlinedButton(
                onPressed: onRefreshQuote,
                style: OutlinedButton.styleFrom(
                  foregroundColor: textColor,
                  side: BorderSide(color: textColor, width: 1.2),
                  minimumSize: const Size(64, 48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppTheme.space12,
                    vertical: AppTheme.space8,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                  ),
                ),
                child: const Text(
                  'Refresh',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFareRow(BuildContext context, String label, double amount) {
    final colorScheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w400,
              height: 16 / 12,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          Text(
            '₦${amount.toStringAsFixed(0)}',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              height: 16 / 12,
              color: colorScheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}
