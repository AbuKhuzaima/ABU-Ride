import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/abu_button.dart';
import '../session_manager.dart';

/// Splash screen that executes startup session restoration and role-aware navigation.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initSession();
    });
  }

  void _initSession() {
    final sessionManager = context.read<SessionManager>();
    sessionManager.restoreSession();
  }

  void _navigateBasedOnSession(SessionManager session) {
    if (!mounted) return;

    if (session.isAuthenticated) {
      if (session.isDriverRole) {
        if (session.isApprovedDriver) {
          if (session.isInDriverMode) {
            Navigator.of(context).pushReplacementNamed('/driver-home');
          } else {
            Navigator.of(context).pushReplacementNamed('/passenger-home');
          }
        } else {
          // Provisioned as driver but pending security vetting or suspended
          Navigator.of(context).pushReplacementNamed('/driver-pending');
        }
      } else {
        // Student or Staff passenger
        Navigator.of(context).pushReplacementNamed('/passenger-home');
      }
    } else if (session.status == SessionStatus.unauthenticated) {
      Navigator.of(context).pushReplacementNamed('/login');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<SessionManager>(
      builder: (context, session, child) {
        // Trigger navigation when status transitions
        if (session.status == SessionStatus.authenticated ||
            session.status == SessionStatus.unauthenticated) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _navigateBasedOnSession(session);
          });
        }

        return Scaffold(
          backgroundColor: AppTheme.abuGreen,
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32.0),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Spacer(),
                    // ABU Ride Brand Icon
                    Container(
                      width: 96,
                      height: 96,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(24),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.15),
                            blurRadius: 16,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: const Center(
                        child: Icon(
                          Icons.directions_car_filled,
                          size: 54,
                          color: AppTheme.abuGreenDark,
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    const Text(
                      'ABU RIDE',
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                        letterSpacing: 1.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Ahmadu Bello University Campus Mobility',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w400,
                        color: Colors.white.withValues(alpha: 0.85),
                        letterSpacing: 0.2,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppTheme.abuGold,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        'SAMARU & KONGO CAMPUSES',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.abuGreenDark,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                    const Spacer(),
                    if (session.status == SessionStatus.error) ...[
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          children: [
                            const Icon(
                              Icons.cloud_off,
                              color: AppTheme.statusError,
                              size: 32,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              session.errorMessage ?? 'Connection Error',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 13,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 12),
                            AbuButton(
                              label: 'Retry Connection',
                              onPressed: _initSession,
                            ),
                            const SizedBox(height: 8),
                            TextButton(
                              onPressed: () {
                                Navigator.of(context)
                                    .pushReplacementNamed('/login');
                              },
                              child: const Text('Proceed to Login'),
                            ),
                          ],
                        ),
                      ),
                    ] else ...[
                      const CircularProgressIndicator(
                        valueColor:
                            AlwaysStoppedAnimation<Color>(AppTheme.abuGold),
                        strokeWidth: 3,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Restoring secure session...',
                        style: TextStyle(
                          fontSize: 13,
                          color: Colors.white.withValues(alpha: 0.8),
                        ),
                      ),
                    ],
                    const SizedBox(height: 32),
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
