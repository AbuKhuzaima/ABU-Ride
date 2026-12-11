import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../shared/widgets/error_banner.dart';
import '../../../../shared/widgets/status_badge.dart';
import '../../../auth/session_manager.dart';
import '../../driver_provider.dart';

/// Shift availability card allowing approved drivers to toggle online / offline state
/// with high-contrast accessibility tokens, 48dp touch targets, and server error handling.
class DriverShiftCard extends StatelessWidget {
  final DriverProvider driverProvider;
  final SessionManager sessionManager;

  const DriverShiftCard({
    super.key,
    required this.driverProvider,
    required this.sessionManager,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final user = sessionManager.currentUser;
    final profile = driverProvider.driverProfile;
    final isOnline = driverProvider.isOnline;
    final isToggling = driverProvider.isTogglingAvailability;

    final borderColor = isOnline
        ? (isDark ? AppTheme.darkPrimary : AppTheme.abuGreen)
        : (isDark ? AppTheme.darkBorder : AppTheme.neutralBorder);

    final cardBg = isOnline
        ? (isDark
            ? AppTheme.darkPrimary.withValues(alpha: 0.12)
            : const Color(0xFFF0FDF4))
        : (Theme.of(context).cardTheme.color ??
            (isDark ? AppTheme.darkSurface : Colors.white));

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        side: BorderSide(color: borderColor, width: isOnline ? 1.5 : 1.0),
      ),
      color: cardBg,
      child: Padding(
        padding: const EdgeInsets.all(AppTheme.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                // Power / Shift Status Avatar
                CircleAvatar(
                  radius: 24,
                  backgroundColor: isOnline
                      ? (isDark
                          ? AppTheme.darkStatusSuccessContainer
                          : AppTheme.statusActive.withValues(alpha: 0.15))
                      : (isDark
                          ? AppTheme.darkSurfaceVariant
                          : AppTheme.textSecondary.withValues(alpha: 0.1)),
                  child: Icon(
                    isOnline ? Icons.power_settings_new : Icons.power_off,
                    color: isOnline
                        ? (isDark
                            ? AppTheme.darkStatusSuccess
                            : AppTheme.statusActive)
                        : (isDark
                            ? AppTheme.darkTextSecondary
                            : AppTheme.textSecondary),
                    size: 26,
                  ),
                ),
                const SizedBox(width: AppTheme.space12),

                // Driver Identity & Status
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        user?.fullName ?? 'Approved Driver',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          height: 22 / 16,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: AppTheme.space4),
                      Row(
                        children: [
                          StatusBadge.availability(isOnline),
                          const SizedBox(width: AppTheme.space8),
                          Text(
                            profile?.vehicleCategory ?? 'TRICYCLE',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              height: 16 / 12,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Availability Switch Trigger (>= 48dp interactive area)
                Semantics(
                  label: isOnline
                      ? 'Driver shift is online. Toggle to go offline.'
                      : 'Driver shift is offline. Toggle to go online.',
                  toggled: isOnline,
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: Center(
                      child: isToggling
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Switch(
                              value: isOnline,
                              activeTrackColor: isDark
                                  ? AppTheme.darkPrimary
                                  : AppTheme.abuGreen,
                              activeThumbColor: Colors.white,
                              onChanged: (val) {
                                driverProvider.toggleAvailability(val);
                              },
                            ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.space8),
            Text(
              isOnline
                  ? 'You are currently visible to campus dispatch and receiving trip requests.'
                  : 'Turn on availability to receive intra-campus ride offers for your assigned zone.',
              style: TextStyle(
                fontSize: 12,
                height: 16 / 12,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            if (driverProvider.availabilityError != null) ...[
              const SizedBox(height: AppTheme.space12),
              ErrorBanner(
                message: driverProvider.availabilityError!,
                onDismiss: () => driverProvider.clearAvailabilityError(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
