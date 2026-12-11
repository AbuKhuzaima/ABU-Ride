import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../data/models/driver_profile_model.dart';
import '../../../../shared/widgets/status_badge.dart';

/// Card presenting verified administrative vehicle accreditation and authorized campus zones
/// from the backend driver operational profile.
class DriverVehicleCard extends StatelessWidget {
  final DriverProfileModel? profile;

  const DriverVehicleCard({
    super.key,
    required this.profile,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;

    final details = profile?.vehicleDetails;
    final plate = details?.plateNumber ?? 'N/A';
    final model = details != null && details.displayName.isNotEmpty
        ? details.displayName
        : 'Registered Campus Vehicle';
    final campuses = profile?.authorizedCampuses.isNotEmpty == true
        ? profile!.authorizedCampuses.join(', ')
        : 'SAMARU';

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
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
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.verified_user_outlined,
                      size: 20,
                      color: isDark ? AppTheme.darkPrimary : AppTheme.abuGreen,
                    ),
                    const SizedBox(width: AppTheme.space8),
                    Text(
                      'Accredited Vehicle',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        height: 20 / 14,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ],
                ),
                StatusBadge(
                  label: profile?.approvalStatus ?? 'APPROVED',
                  backgroundColor: isDark
                      ? AppTheme.darkStatusSuccessContainer
                      : const Color(0xFFE8F5E9),
                  textColor: isDark
                      ? AppTheme.darkStatusSuccess
                      : AppTheme.abuGreenDark,
                ),
              ],
            ),
            const Divider(height: AppTheme.space20),
            _buildDetailRow(
              context,
              label: 'Registration Plate',
              value: plate,
              isBold: true,
            ),
            const SizedBox(height: AppTheme.space8),
            _buildDetailRow(
              context,
              label: 'Category',
              value: profile?.vehicleCategory ?? 'TRICYCLE',
            ),
            const SizedBox(height: AppTheme.space8),
            _buildDetailRow(
              context,
              label: 'Vehicle Model',
              value: model,
            ),
            const SizedBox(height: AppTheme.space8),
            _buildDetailRow(
              context,
              label: 'Authorized Campuses',
              value: campuses,
              isBold: true,
            ),
            const SizedBox(height: AppTheme.space12),
            Container(
              padding: const EdgeInsets.all(AppTheme.space12),
              decoration: BoxDecoration(
                color: isDark
                    ? AppTheme.darkSurfaceVariant
                    : AppTheme.neutralSurfaceVariant,
                borderRadius: BorderRadius.circular(AppTheme.radiusSm),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.security,
                    size: 16,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: AppTheme.space8),
                  Expanded(
                    child: Text(
                      'Accredited under ABU-authorised administration campus transport registry.',
                      style: TextStyle(
                        fontSize: 11,
                        height: 14 / 11,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDetailRow(
    BuildContext context, {
    required String label,
    required String value,
    bool isBold = false,
  }) {
    final colorScheme = Theme.of(context).colorScheme;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: AppTheme.space8),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
              fontSize: 13,
              fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ],
    );
  }
}
