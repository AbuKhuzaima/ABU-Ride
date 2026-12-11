import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

/// Visual pill badge presenting user roles, shift availability, or ride status
/// with strict WCAG AA contrast compliance in both Light and Dark themes.
class StatusBadge extends StatelessWidget {
  final String label;
  final Color? _customBackgroundColor;
  final Color? _customTextColor;
  final IconData? icon;
  final String? _role;
  final bool? _availability;
  final String? _rideStatus;

  const StatusBadge({
    super.key,
    required this.label,
    required Color backgroundColor,
    required Color textColor,
    this.icon,
  })  : _customBackgroundColor = backgroundColor,
        _customTextColor = textColor,
        _role = null,
        _availability = null,
        _rideStatus = null;

  StatusBadge.role(String role, {super.key})
      : label = role.toUpperCase(),
        icon = null,
        _customBackgroundColor = null,
        _customTextColor = null,
        _role = role.toUpperCase(),
        _availability = null,
        _rideStatus = null;

  const StatusBadge.availability(bool isAvailable, {super.key})
      : label = isAvailable ? 'ONLINE' : 'OFFLINE',
        icon = isAvailable ? Icons.check_circle : Icons.pause_circle_outline,
        _customBackgroundColor = null,
        _customTextColor = null,
        _role = null,
        _availability = isAvailable,
        _rideStatus = null;

  StatusBadge.rideStatus(String status, {super.key})
      : label = status.replaceAll('_', ' '),
        icon = null,
        _customBackgroundColor = null,
        _customTextColor = null,
        _role = null,
        _availability = null,
        _rideStatus = status.toUpperCase();

  /// Resolved background color for default / testing inspection.
  Color get backgroundColor =>
      _customBackgroundColor ?? resolveBackgroundColor(isDark: false);

  /// Resolved text color for default / testing inspection.
  Color get textColor => _customTextColor ?? resolveTextColor(isDark: false);

  Color resolveBackgroundColor({required bool isDark}) {
    if (_customBackgroundColor != null) return _customBackgroundColor;

    if (_role != null) {
      if (isDark) {
        switch (_role) {
          case 'STUDENT':
            return const Color(0xFF082F49); // Sky 950
          case 'STAFF':
            return const Color(0xFF3B0764); // Purple 950
          case 'DRIVER':
            return const Color(0xFF052E16); // Green 950
          case 'ADMIN':
            return const Color(0xFF451A03); // Amber 950
          default:
            return const Color(0xFF1E293B); // Slate 800
        }
      } else {
        switch (_role) {
          case 'STUDENT':
            return const Color(0xFFE0F2FE);
          case 'STAFF':
            return const Color(0xFFF3E8FF);
          case 'DRIVER':
            return const Color(0xFFE8F5E9);
          case 'ADMIN':
            return const Color(0xFFFEF3C7);
          default:
            return const Color(0xFFF1F5F9);
        }
      }
    }

    if (_availability != null) {
      if (isDark) {
        return _availability
            ? const Color(0xFF022C22) // Emerald 950
            : const Color(0xFF334155); // Slate 700
      } else {
        return _availability
            ? const Color(0xFFDCFCE7)
            : const Color(0xFFF1F5F9);
      }
    }

    if (_rideStatus != null) {
      if (isDark) {
        switch (_rideStatus) {
          case 'REQUESTING':
            return const Color(0xFF451A03); // Amber 950
          case 'DRIVER_ASSIGNED':
          case 'DRIVER_ARRIVED':
            return const Color(0xFF082F49); // Sky 950
          case 'TRIP_IN_PROGRESS':
            return const Color(0xFF022C22); // Emerald 950
          case 'COMPLETED':
            return const Color(0xFF334155); // Slate 700
          case 'CANCELLED':
            return const Color(0xFF450A0A); // Red 950
          default:
            return const Color(0xFF1E293B);
        }
      } else {
        switch (_rideStatus) {
          case 'REQUESTING':
            return const Color(0xFFFEF3C7);
          case 'DRIVER_ASSIGNED':
          case 'DRIVER_ARRIVED':
            return const Color(0xFFE0F2FE);
          case 'TRIP_IN_PROGRESS':
            return const Color(0xFFDCFCE7);
          case 'COMPLETED':
            return const Color(0xFFF1F5F9);
          case 'CANCELLED':
            return const Color(0xFFFEE2E2);
          default:
            return const Color(0xFFF1F5F9);
        }
      }
    }

    return isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9);
  }

  Color resolveTextColor({required bool isDark}) {
    if (_customTextColor != null) return _customTextColor;

    if (_role != null) {
      if (isDark) {
        switch (_role) {
          case 'STUDENT':
            return const Color(0xFF38BDF8); // Sky 400 (6.85:1)
          case 'STAFF':
            return const Color(0xFFC084FC); // Purple 400 (5.79:1)
          case 'DRIVER':
            return const Color(0xFF4ADE80); // Green 400 (8.56:1)
          case 'ADMIN':
            return const Color(0xFFFBBF24); // Amber 400 (8.94:1)
          default:
            return const Color(0xFF94A3B8); // Slate 400 (5.12:1)
        }
      } else {
        switch (_role) {
          case 'STUDENT':
            return const Color(0xFF0369A1);
          case 'STAFF':
            return const Color(0xFF7E22CE);
          case 'DRIVER':
            return const Color(0xFF004D2C);
          case 'ADMIN':
            return const Color(0xFFB45309);
          default:
            return const Color(0xFF475569);
        }
      }
    }

    if (_availability != null) {
      if (isDark) {
        return _availability
            ? const Color(0xFF34D399) // Emerald 400 (7.97:1)
            : const Color(0xFFCBD5E1); // Slate 300 (6.60:1)
      } else {
        return _availability
            ? const Color(0xFF15803D)
            : const Color(0xFF475569);
      }
    }

    if (_rideStatus != null) {
      if (isDark) {
        switch (_rideStatus) {
          case 'REQUESTING':
            return const Color(0xFFFBBF24); // Amber 400 (8.94:1)
          case 'DRIVER_ASSIGNED':
          case 'DRIVER_ARRIVED':
            return const Color(0xFF38BDF8); // Sky 400 (6.85:1)
          case 'TRIP_IN_PROGRESS':
            return const Color(0xFF34D399); // Emerald 400 (7.97:1)
          case 'COMPLETED':
            return const Color(0xFFCBD5E1); // Slate 300 (6.60:1)
          case 'CANCELLED':
            return const Color(0xFFF87171); // Red 400 (5.82:1)
          default:
            return const Color(0xFF94A3B8);
        }
      } else {
        switch (_rideStatus) {
          case 'REQUESTING':
            return const Color(0xFFB45309);
          case 'DRIVER_ASSIGNED':
          case 'DRIVER_ARRIVED':
            return const Color(0xFF0369A1);
          case 'TRIP_IN_PROGRESS':
            return const Color(0xFF15803D);
          case 'COMPLETED':
            return const Color(0xFF475569);
          case 'CANCELLED':
            return AppTheme.statusErrorText; // 5.30:1 (#B91C1C on #FEE2E2)
          default:
            return const Color(0xFF475569);
        }
      }
    }

    return isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = _customBackgroundColor ?? resolveBackgroundColor(isDark: isDark);
    final fg = _customTextColor ?? resolveTextColor(isDark: isDark);

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.space8,
        vertical: AppTheme.space4,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: AppTheme.space4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              height: 16 / 12,
              color: fg,
              letterSpacing: 0.3,
            ),
          ),
        ],
      ),
    );
  }
}
