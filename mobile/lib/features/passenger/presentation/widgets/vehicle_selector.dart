import 'package:flutter/material.dart';
import '../../../../core/theme/app_theme.dart';

/// Horizontal vehicle category selector displaying backend-supported options:
/// TRICYCLE, CAR, and disabled MOTORCYCLE with neutral "Currently unavailable" copy.
class VehicleSelector extends StatelessWidget {
  final String selectedCategory;
  final ValueChanged<String> onCategorySelected;
  final double? tricycleFare;
  final double? carFare;

  const VehicleSelector({
    super.key,
    required this.selectedCategory,
    required this.onCategorySelected,
    this.tricycleFare,
    this.carFare,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Vehicle Type',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            height: 20 / 14,
            color: colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: AppTheme.space8),
        Row(
          children: [
            // Tricycle Card
            Expanded(
              child: _buildCategoryOption(
                context: context,
                label: 'Tricycle',
                category: 'TRICYCLE',
                icon: Icons.electric_rickshaw,
                isSelected: selectedCategory == 'TRICYCLE',
                fare: tricycleFare,
                onTap: () => onCategorySelected('TRICYCLE'),
              ),
            ),
            const SizedBox(width: AppTheme.space8),

            // Car Card
            Expanded(
              child: _buildCategoryOption(
                context: context,
                label: 'Car',
                category: 'CAR',
                icon: Icons.directions_car,
                isSelected: selectedCategory == 'CAR',
                fare: carFare,
                onTap: () => onCategorySelected('CAR'),
              ),
            ),
            const SizedBox(width: AppTheme.space8),

            // Motorcycle Card (Disabled - Neutral Unavailable State)
            Expanded(
              child: _buildUnavailableOption(context),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCategoryOption({
    required BuildContext context,
    required String label,
    required String category,
    required IconData icon,
    required bool isSelected,
    required double? fare,
    required VoidCallback onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;

    final selectedBg = isDark
        ? AppTheme.darkPrimary.withValues(alpha: 0.15)
        : AppTheme.abuGreen.withValues(alpha: 0.08);
    final unselectedBg = Theme.of(context).cardTheme.color ??
        (isDark ? AppTheme.darkSurface : Colors.white);

    final borderColor = isSelected
        ? (isDark ? AppTheme.darkPrimary : AppTheme.abuGreen)
        : (isDark ? AppTheme.darkBorder : AppTheme.neutralBorder);

    final activeColor = isDark ? AppTheme.darkPrimary : AppTheme.abuGreenDark;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
      child: Container(
        constraints: const BoxConstraints(minHeight: 88.0),
        padding: const EdgeInsets.symmetric(
          horizontal: AppTheme.space8,
          vertical: AppTheme.space12,
        ),
        decoration: BoxDecoration(
          color: isSelected ? selectedBg : unselectedBg,
          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          border: Border.all(
            color: borderColor,
            width: isSelected ? 1.8 : 1.0,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              color: isSelected ? activeColor : colorScheme.onSurfaceVariant,
              size: 26,
            ),
            const SizedBox(height: AppTheme.space4),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                height: 18 / 13,
                color: isSelected ? activeColor : colorScheme.onSurface,
              ),
            ),
            if (fare != null) ...[
              const SizedBox(height: 2),
              Text(
                '₦${fare.toStringAsFixed(0)}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  height: 16 / 12,
                  color: activeColor,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildUnavailableOption(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.neutralBorder;
    final containerBg =
        isDark ? AppTheme.darkSurfaceVariant : AppTheme.neutralSurfaceVariant;
    final badgeBg = isDark ? AppTheme.darkSurface : const Color(0xFFE2E8F0);
    final textMuted =
        isDark ? AppTheme.darkTextSecondary : const Color(0xFF64748B);
    final badgeText =
        isDark ? AppTheme.darkTextSecondary : const Color(0xFF475569);

    return InkWell(
      onTap: () {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Motorcycle service is currently unavailable.'),
            duration: Duration(seconds: 2),
          ),
        );
      },
      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
      child: Container(
        constraints: const BoxConstraints(minHeight: 88.0),
        padding: const EdgeInsets.symmetric(
          horizontal: AppTheme.space8,
          vertical: AppTheme.space12,
        ),
        decoration: BoxDecoration(
          color: containerBg,
          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          border: Border.all(color: borderColor, width: 1.0),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.two_wheeler,
              color: textMuted,
              size: 26,
            ),
            const SizedBox(height: AppTheme.space4),
            Text(
              'Motorcycle',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                height: 18 / 13,
                color: textMuted,
              ),
            ),
            const SizedBox(height: 2),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: badgeBg,
                borderRadius: BorderRadius.circular(AppTheme.radiusSm),
              ),
              child: Text(
                'Currently unavailable',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w500,
                  height: 12 / 9,
                  color: badgeText,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
