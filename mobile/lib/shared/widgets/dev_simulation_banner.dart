import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/network/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../features/auth/session_manager.dart';
import '../../features/driver/driver_provider.dart';
import '../../features/passenger/passenger_booking_provider.dart';

/// Development-only simulation banner and control bottom sheet.
/// Strictly tree-shaken and eliminated from release builds via [kDebugMode].
class DevSimulationBanner extends StatelessWidget {
  const DevSimulationBanner({super.key});

  @override
  Widget build(BuildContext context) {
    if (!kDebugMode) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _showDevSheet(context),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(
            horizontal: AppTheme.space12,
            vertical: 8.0,
          ),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF3E2723) : const Color(0xFFFFF3E0),
            border: Border(
              bottom: BorderSide(
                color:
                    isDark ? const Color(0xFFFFB74D) : const Color(0xFFF57C00),
                width: 1.5,
              ),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.bolt,
                size: 16,
                color:
                    isDark ? const Color(0xFFFFB74D) : const Color(0xFFE65100),
              ),
              const SizedBox(width: AppTheme.space8),
              Text(
                'DEV SIMULATION MODE — Tap for Controls',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.5,
                  color: isDark
                      ? const Color(0xFFFFB74D)
                      : const Color(0xFFE65100),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static void _showDevSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => const _DevSimulationSheet(),
    );
  }
}

class _DevSimulationSheet extends StatefulWidget {
  const _DevSimulationSheet();

  @override
  State<_DevSimulationSheet> createState() => _DevSimulationSheetState();
}

class _DevSimulationSheetState extends State<_DevSimulationSheet> {
  bool _isLoading = false;
  String? _statusMessage;
  bool _isError = false;

  Future<void> _executeDevAction(
    String label,
    Future<dynamic> Function(ApiClient apiClient) action,
  ) async {
    setState(() {
      _isLoading = true;
      _statusMessage = 'Running: $label...';
      _isError = false;
    });

    try {
      final apiClient = Provider.of<ApiClient>(context, listen: false);
      final res = await action(apiClient);

      final msg = res is Map && res.containsKey('message')
          ? res['message'].toString()
          : '$label succeeded';

      if (!mounted) return;

      setState(() {
        _isLoading = false;
        _statusMessage = msg;
        _isError = false;
      });

      // Refresh providers
      final session = Provider.of<SessionManager>(context, listen: false);
      await session.refreshActiveRide();

      if (!mounted) return;
      final driver = Provider.of<DriverProvider>(context, listen: false);
      if (driver.isOnline) {
        await driver.loadAvailableOffers();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _statusMessage = 'Failed: ${e.toString()}';
        _isError = true;
      });
    }
  }

  Future<void> _quickLogin(String email, String password) async {
    setState(() {
      _isLoading = true;
      _statusMessage = 'Logging in as $email...';
      _isError = false;
    });

    try {
      final session = Provider.of<SessionManager>(context, listen: false);
      await session.login(identifier: email, password: password);

      if (!mounted) return;
      final booking =
          Provider.of<PassengerBookingProvider>(context, listen: false);
      await booking.loadLandmarks();

      setState(() {
        _isLoading = false;
        _statusMessage = 'Successfully switched to $email';
        _isError = false;
      });

      // Close bottom sheet on successful login
      Future.delayed(const Duration(milliseconds: 600), () {
        if (mounted) Navigator.of(context).pop();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _statusMessage = 'Login failed: ${e.toString()}';
        _isError = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF1E1E1E) : Colors.white;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.all(AppTheme.space16),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: AppTheme.space16),
                  decoration: BoxDecoration(
                    color: Colors.grey.withAlpha(80),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                children: [
                  const Icon(Icons.bolt, color: Colors.orange, size: 24),
                  const SizedBox(width: AppTheme.space8),
                  Text(
                    'Development Simulation Tools',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppTheme.space8),
              Text(
                'Safely test passenger & driver ride lifecycles on physical devices without physical travel.',
                style: theme.textTheme.bodySmall?.copyWith(color: Colors.grey),
              ),
              const Divider(height: AppTheme.space24),
              if (_statusMessage != null) ...[
                Container(
                  padding: const EdgeInsets.all(AppTheme.space8),
                  margin: const EdgeInsets.only(bottom: AppTheme.space12),
                  decoration: BoxDecoration(
                    color: _isError
                        ? Colors.red.withAlpha(30)
                        : Colors.green.withAlpha(30),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: _isError ? Colors.red : Colors.green,
                      width: 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _isError
                            ? Icons.error_outline
                            : Icons.check_circle_outline,
                        color: _isError ? Colors.red : Colors.green,
                        size: 18,
                      ),
                      const SizedBox(width: AppTheme.space8),
                      Expanded(
                        child: Text(
                          _statusMessage!,
                          style: TextStyle(
                            fontSize: 12,
                            color: _isError ? Colors.red : Colors.green,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              Text(
                'QUICK SWITCH ACCOUNT',
                style: theme.textTheme.labelSmall?.copyWith(
                  letterSpacing: 1.0,
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.primary,
                ),
              ),
              const SizedBox(height: AppTheme.space8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.school, size: 16),
                      label: const Text('Student Aliyu',
                          style: TextStyle(fontSize: 12)),
                      onPressed: _isLoading
                          ? null
                          : () => _quickLogin(
                                'aliyu@abu.edu.ng',
                                'SecurePass123!',
                              ),
                    ),
                  ),
                  const SizedBox(width: AppTheme.space8),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.drive_eta, size: 16),
                      label: const Text('Driver Garba',
                          style: TextStyle(fontSize: 12)),
                      onPressed: _isLoading
                          ? null
                          : () => _quickLogin(
                                'garba.driver@abu.edu.ng',
                                'DriverPass123!',
                              ),
                    ),
                  ),
                ],
              ),
              const Divider(height: AppTheme.space24),
              Text(
                'RIDE LIFECYCLE DISPATCH TRIGGERS',
                style: theme.textTheme.labelSmall?.copyWith(
                  letterSpacing: 1.0,
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.primary,
                ),
              ),
              const SizedBox(height: AppTheme.space8),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.abuGreen,
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.add_alert, size: 18),
                label:
                    const Text('Create Test Ride Offer (Dispatches to Driver)'),
                onPressed: _isLoading
                    ? null
                    : () => _executeDevAction(
                          'Create Ride Offer',
                          (c) => c.post(
                            '/dev/simulation/create-ride-offer',
                            body: {
                              'campus': 'SAMARU',
                              'vehicle_category': 'TRICYCLE',
                            },
                          ),
                        ),
              ),
              const SizedBox(height: AppTheme.space8),
              OutlinedButton.icon(
                icon: const Icon(Icons.check_circle, size: 18),
                label: const Text('Simulate Driver Accept (Garba)'),
                onPressed: _isLoading
                    ? null
                    : () => _executeDevAction(
                          'Driver Accept',
                          (c) => c.post(
                            '/dev/simulation/simulate-driver-accept',
                            body: {},
                          ),
                        ),
              ),
              const SizedBox(height: AppTheme.space8),
              OutlinedButton.icon(
                icon: const Icon(Icons.pin_drop, size: 18),
                label: const Text('Simulate Driver Arrival at Pickup'),
                onPressed: _isLoading
                    ? null
                    : () => _executeDevAction(
                          'Driver Arrival',
                          (c) => c.post(
                            '/dev/simulation/simulate-driver-arrival',
                            body: {},
                          ),
                        ),
              ),
              const SizedBox(height: AppTheme.space8),
              OutlinedButton.icon(
                icon: const Icon(Icons.directions_car, size: 18),
                label: const Text('Simulate Start Trip'),
                onPressed: _isLoading
                    ? null
                    : () => _executeDevAction(
                          'Start Trip',
                          (c) => c.post(
                            '/dev/simulation/simulate-start-trip',
                            body: {},
                          ),
                        ),
              ),
              const SizedBox(height: AppTheme.space8),
              OutlinedButton.icon(
                icon: const Icon(Icons.flag, size: 18),
                label: const Text('Simulate Complete Trip'),
                onPressed: _isLoading
                    ? null
                    : () => _executeDevAction(
                          'Complete Trip',
                          (c) => c.post(
                            '/dev/simulation/simulate-complete-trip',
                            body: {},
                          ),
                        ),
              ),
              const Divider(height: AppTheme.space24),
              Text(
                'TEST STATE RESET',
                style: theme.textTheme.labelSmall?.copyWith(
                  letterSpacing: 1.0,
                  fontWeight: FontWeight.bold,
                  color: Colors.red,
                ),
              ),
              const SizedBox(height: AppTheme.space8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.red,
                  side: const BorderSide(color: Colors.red),
                ),
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Reset Active Test State'),
                onPressed: _isLoading
                    ? null
                    : () => _executeDevAction(
                          'Reset Test State',
                          (c) => c.post(
                            '/dev/simulation/reset-test-state',
                            body: {},
                          ),
                        ),
              ),
              const SizedBox(height: AppTheme.space16),
            ],
          ),
        ),
      ),
    );
  }
}
