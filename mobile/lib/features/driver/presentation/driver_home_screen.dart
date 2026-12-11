import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/repositories/driver_repository.dart';
import '../../../shared/widgets/abu_app_bar.dart';
import '../../../shared/widgets/dev_simulation_banner.dart';
import '../../../shared/widgets/error_banner.dart';
import '../../auth/session_manager.dart';
import '../driver_provider.dart';
import 'driver_navigation_map.dart';
import 'widgets/driver_active_trip_card.dart';
import 'widgets/driver_earnings_card.dart';
import 'widgets/driver_offers_queue.dart';
import 'widgets/driver_shift_card.dart';
import 'widgets/driver_vehicle_card.dart';

/// Primary operational console for accredited ABU Ride drivers.
/// Conforms strictly to backend authorization, provides online/offline controls,
/// active trip management (Arrive -> Start -> Complete), available dispatch queue,
/// and safe mode-switching.
class DriverHomeScreen extends StatefulWidget {
  const DriverHomeScreen({super.key});

  @override
  State<DriverHomeScreen> createState() => _DriverHomeScreenState();
}

class _DriverHomeScreenState extends State<DriverHomeScreen> {
  int _selectedTabIndex = 0;

  @override
  Widget build(BuildContext context) {
    final existingProvider = Provider.of<DriverProvider?>(context);
    if (existingProvider != null) {
      return _buildWithProvider(context, existingProvider);
    }

    // Auto-create DriverProvider fallback from ambient services
    final apiClient = Provider.of<ApiClient>(context);
    final session = Provider.of<SessionManager>(context);

    return ChangeNotifierProvider<DriverProvider>(
      create: (_) => DriverProvider(
        driverRepository: DriverRepository(apiClient: apiClient),
        sessionManager: session,
      )..loadDriverState(),
      child: Consumer<DriverProvider>(
        builder: (ctx, driver, _) => _buildWithProvider(ctx, driver),
      ),
    );
  }

  Widget _buildWithProvider(BuildContext context, DriverProvider driver) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Consumer<SessionManager>(
      builder: (context, session, child) {
        final profile = session.driverProfile;
        final activeRide = session.activeRide;
        final hasActiveDriverTrip = activeRide != null &&
            activeRide.driverId == session.currentUser?.id &&
            !activeRide.isTerminal;

        return Scaffold(
          appBar: AbuAppBar(
            title: 'Driver Console',
            actions: [
              IconButton(
                icon: const Icon(Icons.history),
                tooltip: 'Trip History',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () {
                  Navigator.of(context).pushNamed('/history');
                },
              ),
              IconButton(
                icon: const Icon(Icons.person_outline),
                tooltip: 'Account Profile',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () {
                  Navigator.of(context).pushNamed('/profile');
                },
              ),
            ],
          ),
          body: Column(
            children: [
              const DevSimulationBanner(),
              Expanded(
                child: IndexedStack(
                  index: _selectedTabIndex,
                  children: [
                    RefreshIndicator(
                      color: isDark ? AppTheme.darkPrimary : AppTheme.abuGreen,
                      onRefresh: () async {
                        await driver.loadDriverState(silent: true);
                        await session.refreshDriverProfile();
                        await session.refreshActiveRide();
                      },
                      child: SingleChildScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppTheme.space16,
                          vertical: AppTheme.space16,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // 1. Shift Availability Status Card
                            DriverShiftCard(
                              driverProvider: driver,
                              sessionManager: session,
                            ),

                            const SizedBox(height: AppTheme.space12),

                            // Gross Recorded Fares Summary Card
                            DriverEarningsCard(driverProvider: driver),

                            const SizedBox(height: AppTheme.space12),

                            // 2. Mode Switcher Banner (Passenger <-> Driver)
                            _buildModeSwitcherBanner(
                              context: context,
                              session: session,
                              hasActiveDriverTrip: hasActiveDriverTrip,
                            ),

                            if (driver.errorMessage != null) ...[
                              const SizedBox(height: AppTheme.space12),
                              ErrorBanner(
                                message: driver.errorMessage!,
                                onDismiss: () => driver.clearErrorMessage(),
                              ),
                            ],

                            // 3. Active Assigned Trip (if currently assigned)
                            if (hasActiveDriverTrip) ...[
                              const SizedBox(height: AppTheme.space16),
                              DriverActiveTripCard(
                                activeRide: activeRide,
                                driverProvider: driver,
                              ),
                            ],

                            // 4. Dispatch Queue / Available Offers (when online and no active trip)
                            if (!hasActiveDriverTrip) ...[
                              const SizedBox(height: AppTheme.space16),
                              DriverOffersQueue(driverProvider: driver),
                            ],

                            const SizedBox(height: AppTheme.space16),

                            // 5. Accredited Vehicle & Authorized Campuses Card
                            DriverVehicleCard(profile: profile),

                            const SizedBox(height: AppTheme.space32),
                          ],
                        ),
                      ),
                    ),
                    DriverNavigationMap(
                      driverProvider: driver,
                      sessionManager: session,
                      isActive: _selectedTabIndex == 1,
                    ),
                  ],
                ),
              ),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _selectedTabIndex,
            onDestinationSelected: (index) {
              setState(() => _selectedTabIndex = index);
            },
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.dashboard_outlined),
                selectedIcon: Icon(Icons.dashboard),
                label: 'Dashboard',
              ),
              NavigationDestination(
                icon: Icon(Icons.map_outlined),
                selectedIcon: Icon(Icons.map),
                label: 'Map',
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildModeSwitcherBanner({
    required BuildContext context,
    required SessionManager session,
    required bool hasActiveDriverTrip,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.neutralBorder;

    if (hasActiveDriverTrip) {
      return Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppTheme.space12,
          vertical: AppTheme.space8,
        ),
        decoration: BoxDecoration(
          color: isDark
              ? AppTheme.darkSurfaceVariant
              : AppTheme.neutralSurfaceVariant,
          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          border: Border.all(color: borderColor),
        ),
        child: Row(
          children: [
            Icon(
              Icons.lock_outline,
              size: 18,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: AppTheme.space8),
            Expanded(
              child: Text(
                'Active trip in progress. Passenger mode is locked until completion.',
                style: TextStyle(
                  fontSize: 12,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.space12,
        vertical: AppTheme.space8,
      ),
      decoration: BoxDecoration(
        color: Theme.of(context).cardTheme.color ??
            (isDark ? AppTheme.darkSurface : Colors.white),
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              'Need to book a campus ride?',
              style: TextStyle(
                fontSize: 12,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              foregroundColor:
                  isDark ? AppTheme.darkPrimary : AppTheme.abuGreen,
            ),
            onPressed: () {
              final ok = session.toggleAppMode();
              if (ok) {
                Navigator.of(context).pushReplacementNamed('/passenger-home');
              } else if (session.errorMessage != null) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    backgroundColor: AppTheme.statusError,
                    content: Text(session.errorMessage!),
                  ),
                );
              }
            },
            child: const Text(
              'Switch to Passenger',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
