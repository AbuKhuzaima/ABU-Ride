import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

/// Reusable banner presenting backend API validation, authorization, or network errors
/// with verified contrast compliance in both Light and Dark themes.
class ErrorBanner extends StatelessWidget {
  final String message;
  final VoidCallback? onDismiss;

  const ErrorBanner({
    super.key,
    required this.message,
    this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    if (message.isEmpty) return const SizedBox.shrink();

    final isDark = Theme.of(context).brightness == Brightness.dark;

    final bgColor = isDark
        ? AppTheme.darkStatusErrorContainer
        : AppTheme.statusError.withValues(alpha: 0.08);
    final borderColor = isDark
        ? const Color(0xFF7F1D1D)
        : AppTheme.statusError.withValues(alpha: 0.4);
    final iconColor = isDark ? AppTheme.darkStatusError : AppTheme.statusError;
    final textColor =
        isDark ? AppTheme.darkStatusErrorText : AppTheme.statusErrorText;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.error_outline,
            color: iconColor,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: textColor,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          if (onDismiss != null)
            Semantics(
              label: 'Dismiss error message',
              button: true,
              child: IconButton(
                icon: const Icon(Icons.close, size: 18),
                color: iconColor,
                tooltip: 'Dismiss',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: onDismiss,
              ),
            ),
        ],
      ),
    );
  }
}
