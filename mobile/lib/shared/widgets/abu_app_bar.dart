import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

/// Standard AppBar for ABU Ride screens.
class AbuAppBar extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final List<Widget>? actions;
  final Widget? leading;
  final bool showLogo;

  const AbuAppBar({
    super.key,
    required this.title,
    this.actions,
    this.leading,
    this.showLogo = false,
  });

  @override
  Widget build(BuildContext context) {
    return AppBar(
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showLogo) ...[
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: AppTheme.abuGold,
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Icon(
                Icons.directions_car_filled,
                size: 18,
                color: AppTheme.abuGreenDark,
              ),
            ),
            const SizedBox(width: 8),
          ],
          Text(title),
        ],
      ),
      leading: leading,
      actions: actions,
    );
  }

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);
}
