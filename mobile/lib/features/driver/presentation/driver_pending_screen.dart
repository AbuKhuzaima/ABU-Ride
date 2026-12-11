import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/abu_app_bar.dart';
import '../../../shared/widgets/abu_button.dart';
import '../../../shared/widgets/status_badge.dart';
import '../../auth/session_manager.dart';

/// Screen presented to provisioned driver accounts whose operational profile
/// is pending administrative review, rejected, or suspended.
class DriverPendingScreen extends StatefulWidget {
  const DriverPendingScreen({super.key});

  @override
  State<DriverPendingScreen> createState() => _DriverPendingScreenState();
}

class _DriverPendingScreenState extends State<DriverPendingScreen> {
  bool _isChecking = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;

    return Consumer<SessionManager>(
      builder: (_, session, child) {
        final profile = session.driverProfile;
        final status = profile?.approvalStatus ?? 'PENDING';
        final isSuspended = profile?.isSuspended == true;

        final badgeBg = isSuspended
            ? (isDark
                ? AppTheme.darkStatusErrorContainer
                : const Color(0xFFFEE2E2))
            : (isDark
                ? AppTheme.darkStatusWarningContainer
                : const Color(0xFFFEF3C7));

        final badgeText = isSuspended
            ? (isDark ? AppTheme.darkStatusErrorText : AppTheme.statusErrorText)
            : (isDark
                ? AppTheme.darkStatusWarning
                : AppTheme.statusWarningText);

        final iconBg = isSuspended
            ? (isDark
                ? AppTheme.darkStatusErrorContainer
                : AppTheme.statusError.withValues(alpha: 0.12))
            : (isDark
                ? AppTheme.darkSecondary.withValues(alpha: 0.2)
                : AppTheme.abuGold.withValues(alpha: 0.18));

        final iconColor = isSuspended
            ? (isDark ? AppTheme.darkStatusError : AppTheme.statusError)
            : (isDark ? AppTheme.darkSecondary : const Color(0xFF997A00));

        return Scaffold(
          appBar: AbuAppBar(
            title: 'Driver Accreditation Status',
            actions: [
              IconButton(
                icon: const Icon(Icons.logout),
                tooltip: 'Log Out',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () async {
                  await session.logout();
                  if (context.mounted) {
                    Navigator.of(context).pushReplacementNamed('/login');
                  }
                },
              ),
            ],
          ),
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTheme.space24,
                  vertical: AppTheme.space20,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 80,
                      height: 80,
                      decoration: BoxDecoration(
                        color: iconBg,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        isSuspended ? Icons.gavel : Icons.pending_actions,
                        size: 42,
                        color: iconColor,
                      ),
                    ),
                    const SizedBox(height: AppTheme.space20),
                    Text(
                      isSuspended
                          ? 'Driver Account Suspended'
                          : 'Accreditation Pending Review',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: AppTheme.space8),
                    StatusBadge(
                      label: status.toUpperCase(),
                      backgroundColor: badgeBg,
                      textColor: badgeText,
                    ),
                    const SizedBox(height: AppTheme.space16),
                    Text(
                      isSuspended
                          ? 'This driver profile has been suspended under campus safety protocols. Please contact ABU-authorised administration for inspection and reactivation.'
                          : 'Your driver onboarding record has been provisioned and is currently undergoing administrative and vehicle inspection with ABU-authorised administration.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: colorScheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: AppTheme.space24),
                    AbuButton(
                      label: 'Check Accreditation Status',
                      icon: Icons.refresh,
                      isLoading: _isChecking,
                      onPressed: () async {
                        setState(() => _isChecking = true);
                        await session.restoreSession();
                        if (!context.mounted) return;
                        setState(() => _isChecking = false);
                        if (session.isApprovedDriver) {
                          Navigator.of(context)
                              .pushReplacementNamed('/driver-home');
                        } else {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Status: ${session.driverProfile?.approvalStatus ?? "PENDING"}. Inspection still in progress.',
                              ),
                            ),
                          );
                        }
                      },
                    ),
                    const SizedBox(height: AppTheme.space12),
                    AbuButton.outlined(
                      label: 'Continue as Passenger',
                      onPressed: () {
                        session.toggleAppMode();
                        Navigator.of(context)
                            .pushReplacementNamed('/passenger-home');
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
