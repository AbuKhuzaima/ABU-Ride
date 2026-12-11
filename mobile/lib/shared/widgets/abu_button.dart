import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

enum AbuButtonVariant {
  primary,
  outlined,
  danger,
}

/// Reusable primary, outlined, and danger action button adhering to the
/// 48dp minimum touch target standard and ABU Ride design tokens in Light & Dark modes.
class AbuButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool isLoading;
  final bool isOutlined;
  final AbuButtonVariant variant;
  final IconData? icon;
  final Color? backgroundColor;
  final Color? textColor;
  final double minHeight;

  const AbuButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isLoading = false,
    this.isOutlined = false,
    this.variant = AbuButtonVariant.primary,
    this.icon,
    this.backgroundColor,
    this.textColor,
    this.minHeight = 48.0,
  });

  const AbuButton.outlined({
    super.key,
    required this.label,
    required this.onPressed,
    this.isLoading = false,
    this.icon,
    this.backgroundColor,
    this.textColor,
    this.minHeight = 48.0,
  })  : isOutlined = true,
        variant = AbuButtonVariant.outlined;

  const AbuButton.danger({
    super.key,
    required this.label,
    required this.onPressed,
    this.isLoading = false,
    this.icon,
    this.backgroundColor,
    this.textColor,
    this.minHeight = 48.0,
  })  : isOutlined = true,
        variant = AbuButtonVariant.danger;

  @override
  Widget build(BuildContext context) {
    final effectiveVariant = isOutlined
        ? (variant == AbuButtonVariant.danger
            ? AbuButtonVariant.danger
            : AbuButtonVariant.outlined)
        : variant;

    final isDark = Theme.of(context).brightness == Brightness.dark;

    switch (effectiveVariant) {
      case AbuButtonVariant.danger:
        final dangerColor =
            isDark ? AppTheme.darkStatusError : AppTheme.statusError;
        final fgColor = textColor ??
            (isDark ? AppTheme.darkStatusError : AppTheme.statusErrorText);
        final borderColor = backgroundColor ?? dangerColor;

        return OutlinedButton(
          onPressed: isLoading ? null : onPressed,
          style: OutlinedButton.styleFrom(
            side: BorderSide(
              color: borderColor,
              width: 1.5,
            ),
            foregroundColor: fgColor,
            minimumSize: Size.fromHeight(minHeight),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppTheme.radiusMd),
            ),
            textStyle: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              height: 20 / 15,
            ),
          ),
          child: _buildChild(fgColor),
        );

      case AbuButtonVariant.outlined:
        final primaryColor = Theme.of(context).colorScheme.primary;
        final color = textColor ?? primaryColor;
        final borderColor = backgroundColor ?? primaryColor;

        return OutlinedButton(
          onPressed: isLoading ? null : onPressed,
          style: OutlinedButton.styleFrom(
            side: BorderSide(
              color: borderColor,
              width: 1.5,
            ),
            foregroundColor: color,
            minimumSize: Size.fromHeight(minHeight),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppTheme.radiusMd),
            ),
            textStyle: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              height: 20 / 15,
            ),
          ),
          child: _buildChild(color),
        );

      case AbuButtonVariant.primary:
        final bg = backgroundColor ?? Theme.of(context).colorScheme.primary;
        final fg = textColor ?? Theme.of(context).colorScheme.onPrimary;

        return ElevatedButton(
          onPressed: isLoading ? null : onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: bg,
            foregroundColor: fg,
            minimumSize: Size.fromHeight(minHeight),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppTheme.radiusMd),
            ),
            textStyle: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              height: 20 / 15,
              letterSpacing: 0.1,
            ),
          ),
          child: _buildChild(fg),
        );
    }
  }

  Widget _buildChild(Color color) {
    if (isLoading) {
      return SizedBox(
        height: 20,
        width: 20,
        child: CircularProgressIndicator(
          strokeWidth: 2.2,
          valueColor: AlwaysStoppedAnimation<Color>(color),
        ),
      );
    }

    if (icon != null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: AppTheme.space8),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
    }

    return Text(label, overflow: TextOverflow.ellipsis);
  }
}
