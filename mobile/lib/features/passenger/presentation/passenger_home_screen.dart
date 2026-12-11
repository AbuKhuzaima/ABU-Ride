import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../../../core/network/api_client.dart';
import '../../../core/storage/guest_storage_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/repositories/landmark_repository.dart';
import '../../../data/repositories/quote_repository.dart';
import '../../../data/repositories/ride_repository.dart';
import '../../../shared/widgets/abu_app_bar.dart';
import '../../../shared/widgets/abu_button.dart';
import '../../../shared/widgets/abu_text_field.dart';
import '../../../shared/widgets/dev_simulation_banner.dart';
import '../../../shared/widgets/error_banner.dart';
import '../../../shared/widgets/loading_indicator.dart';
import '../../../shared/widgets/status_badge.dart';
import '../../auth/session_manager.dart';
import '../passenger_booking_provider.dart';
import 'widgets/active_ride_card.dart';
import 'widgets/fare_estimate_card.dart';
import 'widgets/landmark_route_card.dart';
import 'widgets/map_pin_picker_sheet.dart';
import 'widgets/vehicle_selector.dart';

/// Primary dashboard for passengers (Students, Staff, and drivers in passenger mode).
/// Includes campus wayfinding, dynamic fare estimates, atomic booking, and active ride tracking.
class PassengerHomeScreen extends StatefulWidget {
  const PassengerHomeScreen({super.key});

  @override
  State<PassengerHomeScreen> createState() => _PassengerHomeScreenState();
}

class _PassengerHomeScreenState extends State<PassengerHomeScreen> {
  final TextEditingController _notesController = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<PassengerBookingProvider?>()?.loadLandmarks();
      }
    });
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final existingBooking = Provider.of<PassengerBookingProvider?>(context);
    if (existingBooking != null) {
      return _buildWithProvider(context, existingBooking);
    }

    // Fallback: auto-create PassengerBookingProvider using ApiClient and SessionManager
    final apiClient = Provider.of<ApiClient>(context);
    final session = Provider.of<SessionManager>(context);
    final guestStorage = Provider.of<IGuestStorageService?>(context);

    return ChangeNotifierProvider<PassengerBookingProvider>(
      create: (_) => PassengerBookingProvider(
        landmarkRepository: LandmarkRepository(apiClient: apiClient),
        quoteRepository: QuoteRepository(apiClient: apiClient),
        rideRepository:
            RideRepository(apiClient: apiClient, guestStorage: guestStorage),
        sessionManager: session,
      )..loadLandmarks(),
      child: Consumer<PassengerBookingProvider>(
        builder: (ctx, booking, _) => _buildWithProvider(ctx, booking),
      ),
    );
  }

  Widget _buildWithProvider(
      BuildContext context, PassengerBookingProvider booking) {
    return Consumer<SessionManager>(
      builder: (context, session, child) {
        final user = session.currentUser;
        final activeRide = session.activeRide;

        return Scaffold(
          appBar: AbuAppBar(
            title: 'ABU Ride',
            showLogo: true,
            actions: [
              IconButton(
                icon: const Icon(Icons.history),
                tooltip: 'Ride History',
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
                child: RefreshIndicator(
                  color: AppTheme.abuGreen,
                  onRefresh: () async {
                    await session.refreshActiveRide();
                    await booking.loadLandmarks(forceRefresh: true);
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
                        // 1. Greeting & Profile Header
                        _buildProfileHeader(context, user),

                        // 2. Mode Switcher Banner (Visible only if user is an approved driver)
                        if (session.isApprovedDriver) ...[
                          const SizedBox(height: AppTheme.space12),
                          _buildDriverModeSwitcher(context, session),
                        ],

                        // 3. Active Ride Recovery Card (if trip is active)
                        if (activeRide != null) ...[
                          const SizedBox(height: AppTheme.space16),
                          ActiveRideCard(
                            activeRide: activeRide,
                            isCancelling: booking.isCancelling,
                            onCancelRequested: ([reason]) async {
                              final ok = await booking.cancelActiveRide(
                                reason: reason,
                              );
                              if (context.mounted) {
                                if (ok) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content:
                                          Text('Ride cancelled successfully.'),
                                    ),
                                  );
                                } else if (booking.cancellationError != null) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      backgroundColor: AppTheme.statusError,
                                      content: Text(booking.cancellationError!),
                                    ),
                                  );
                                }
                              }
                            },
                          ),
                        ],

                        const SizedBox(height: AppTheme.space20),

                        // 4. Campus Zone Selector
                        _buildCampusSelector(context, booking),

                        const SizedBox(height: AppTheme.space16),

                        // 5. Wayfinding Landmark Route Card (Pickup & Destination)
                        if (booking.isLoadingLandmarks &&
                            booking.availableLandmarks.isEmpty) ...[
                          const Padding(
                            padding: EdgeInsets.symmetric(
                                vertical: AppTheme.space16),
                            child: LoadingIndicator(
                              message: 'Loading campus landmarks...',
                            ),
                          ),
                        ] else ...[
                          // Quick Action Buttons for Smart Pickup (Locate Me & Choose on Map)
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  icon: booking.isLocatingMe
                                      ? const SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2),
                                        )
                                      : const Icon(Icons.my_location, size: 16),
                                  label: const Text(
                                    'Locate Me',
                                    style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size.fromHeight(40),
                                    foregroundColor:
                                        Theme.of(context).colorScheme.primary,
                                    side: BorderSide(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primary
                                          .withValues(alpha: 0.4),
                                    ),
                                  ),
                                  onPressed: booking.isLocatingMe
                                      ? null
                                      : () async {
                                          await booking.locateMe();
                                          if (booking.locationFixError !=
                                                  null &&
                                              context.mounted) {
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                    booking.locationFixError!),
                                                backgroundColor:
                                                    AppTheme.statusError,
                                              ),
                                            );
                                          }
                                        },
                                ),
                              ),
                              const SizedBox(width: AppTheme.space8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  icon:
                                      const Icon(Icons.map_outlined, size: 16),
                                  label: const Text(
                                    'Choose on Map',
                                    style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size.fromHeight(40),
                                    foregroundColor:
                                        Theme.of(context).colorScheme.primary,
                                    side: BorderSide(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primary
                                          .withValues(alpha: 0.4),
                                    ),
                                  ),
                                  onPressed: () async {
                                    final counterpart = (booking
                                                    .destinationLocation
                                                    ?.latitude !=
                                                null &&
                                            booking.destinationLocation
                                                    ?.longitude !=
                                                null)
                                        ? LatLng(
                                            booking
                                                .destinationLocation!.latitude!,
                                            booking.destinationLocation!
                                                .longitude!)
                                        : null;
                                    final res = await MapPinPickerSheet.show(
                                      context: context,
                                      title: 'Choose Pickup on Map',
                                      campus: booking.selectedCampus,
                                      isPickup: true,
                                      counterpartLocation: counterpart,
                                      counterpartLabel: 'Destination',
                                    );
                                    if (res != null) {
                                      booking.setCustomPickup(
                                        latitude: res.latitude,
                                        longitude: res.longitude,
                                        name: res.name,
                                        pickupInstructions: res.instructions,
                                      );
                                    }
                                  },
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppTheme.space12),

                          if (booking.landmarksError == null)
                            LandmarkRouteCard(
                              campus: booking.selectedCampus,
                              availableLandmarks: booking.availableLandmarks,
                              pickupLandmark: booking.pickupLandmark,
                              destinationLandmark: booking.destinationLandmark,
                              onPickupSelected: (lm) =>
                                  booking.setPickupLandmark(lm),
                              onDestinationSelected: (lm) =>
                                  booking.setDestinationLandmark(lm),
                              onSwapLandmarks: () => booking.swapLandmarks(),
                              onClearPickup: () =>
                                  booking.clearPickupLandmark(),
                              onClearDestination: () =>
                                  booking.clearDestinationLandmark(),
                              isLocatingMe: booking.isLocatingMe,
                              onLocateMe: () async {
                                await booking.locateMe();
                                if (booking.locationFixError != null &&
                                    context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(booking.locationFixError!),
                                      backgroundColor: AppTheme.statusError,
                                    ),
                                  );
                                }
                              },
                              onPickPickupOnMap: () async {
                                final counterpart = (booking.destinationLocation
                                                ?.latitude !=
                                            null &&
                                        booking.destinationLocation
                                                ?.longitude !=
                                            null)
                                    ? LatLng(
                                        booking.destinationLocation!.latitude!,
                                        booking.destinationLocation!.longitude!)
                                    : null;
                                final res = await MapPinPickerSheet.show(
                                  context: context,
                                  title: 'Choose Pickup on Map',
                                  campus: booking.selectedCampus,
                                  isPickup: true,
                                  counterpartLocation: counterpart,
                                  counterpartLabel: 'Destination',
                                );
                                if (res != null) {
                                  booking.setCustomPickup(
                                    latitude: res.latitude,
                                    longitude: res.longitude,
                                    name: res.name,
                                    pickupInstructions: res.instructions,
                                  );
                                }
                              },
                              onPickDestinationOnMap: () async {
                                final counterpart =
                                    (booking.pickupLocation?.latitude != null &&
                                            booking.pickupLocation?.longitude !=
                                                null)
                                        ? LatLng(
                                            booking.pickupLocation!.latitude!,
                                            booking.pickupLocation!.longitude!)
                                        : null;
                                final res = await MapPinPickerSheet.show(
                                  context: context,
                                  title: 'Choose Destination on Map',
                                  campus: booking.selectedCampus,
                                  isPickup: false,
                                  counterpartLocation: counterpart,
                                  counterpartLabel: 'Pickup',
                                );
                                if (res != null) {
                                  booking.setCustomDestination(
                                    latitude: res.latitude,
                                    longitude: res.longitude,
                                    name: res.name,
                                  );
                                }
                              },
                            )
                          else ...[
                            const SizedBox(height: AppTheme.space12),
                            ErrorBanner(message: booking.landmarksError!),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                onPressed: booking.isLoadingLandmarks
                                    ? null
                                    : () => booking.loadLandmarks(
                                        forceRefresh: true),
                                icon: const Icon(Icons.refresh),
                                label: const Text('Retry loading landmarks'),
                              ),
                            ),
                          ],
                        ],

                        const SizedBox(height: AppTheme.space16),

                        // 6. Vehicle Category Selector
                        VehicleSelector(
                          selectedCategory: booking.selectedVehicleCategory,
                          onCategorySelected: (cat) =>
                              booking.setVehicleCategory(cat),
                          tricycleFare:
                              booking.selectedVehicleCategory == 'TRICYCLE'
                                  ? booking.currentQuote?.totalFare
                                  : null,
                          carFare: booking.selectedVehicleCategory == 'CAR'
                              ? booking.currentQuote?.totalFare
                              : null,
                        ),

                        // Error Banners if any
                        if (booking.quoteError != null) ...[
                          const SizedBox(height: AppTheme.space12),
                          ErrorBanner(
                            message: booking.quoteError!,
                            onDismiss: () => booking.clearQuoteError(),
                          ),
                        ],
                        if (booking.bookingError != null) ...[
                          const SizedBox(height: AppTheme.space12),
                          ErrorBanner(
                            message: booking.bookingError!,
                            onDismiss: () => booking.clearBookingError(),
                          ),
                        ],
                        if (booking.cancellationError != null) ...[
                          const SizedBox(height: AppTheme.space12),
                          ErrorBanner(
                            message: booking.cancellationError!,
                            onDismiss: () => booking.clearCancellationError(),
                          ),
                        ],

                        // 7. Dynamic Fare Estimate Card (Appears once quote is generated)
                        if (booking.isLoadingQuote) ...[
                          const SizedBox(height: AppTheme.space20),
                          const LoadingIndicator(
                            message: 'Calculating campus fare quote...',
                          ),
                        ] else if (booking.currentQuote != null) ...[
                          const SizedBox(height: AppTheme.space16),
                          FareEstimateCard(
                            quote: booking.currentQuote!,
                            countdownSeconds: booking.quoteCountdownSeconds,
                            onRefreshQuote: () => booking.requestFareQuote(),
                          ),
                          const SizedBox(height: AppTheme.space16),

                          // Optional Trip Notes
                          AbuTextField(
                            controller: _notesController,
                            label: 'Driver note (optional)',
                            hint: 'e.g. Waiting near faculty entrance',
                            prefixIcon: Icons.note_alt_outlined,
                            maxLength: 100,
                          ),
                          const SizedBox(height: AppTheme.space12),

                          // Book Ride CTA Button
                          AbuButton(
                            label: booking.isQuoteExpired
                                ? 'Quote Expired — Refresh to Book'
                                : 'Book ${booking.selectedVehicleCategory} Now',
                            isLoading: booking.isBooking,
                            icon: Icons.check_circle_outline,
                            onPressed: booking.isQuoteExpired
                                ? () => booking.requestFareQuote()
                                : () async {
                                    final ride = await booking.bookRide(
                                      notes: _notesController.text,
                                    );
                                    if (ride != null && context.mounted) {
                                      _notesController.clear();
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                          backgroundColor:
                                              AppTheme.abuGreenDark,
                                          content: Text(
                                            'Ride booked successfully! Code: ${ride.rideCode ?? (ride.id.length >= 8 ? ride.id.substring(0, 8).toUpperCase() : ride.id.toUpperCase())}',
                                          ),
                                        ),
                                      );
                                    }
                                  },
                          ),
                        ],

                        const SizedBox(height: AppTheme.space32),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildProfileHeader(BuildContext context, dynamic user) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final avatarBg = isDark
        ? AppTheme.darkPrimary.withValues(alpha: 0.15)
        : const Color(0xFFE8F5E9);
    final avatarIcon = isDark ? AppTheme.darkPrimary : AppTheme.abuGreenDark;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.neutralBorder;

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        side: BorderSide(color: borderColor, width: 1.0),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppTheme.space16),
        child: Row(
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: avatarBg,
              child: Icon(
                Icons.person,
                color: avatarIcon,
                size: 26,
              ),
            ),
            const SizedBox(width: AppTheme.space12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    user?.fullName ?? 'ABU Passenger',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      height: 22 / 16,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: AppTheme.space4),
                  Row(
                    children: [
                      if (user != null) StatusBadge.role(user.role),
                      const SizedBox(width: AppTheme.space8),
                      Expanded(
                        child: Text(
                          user?.matricNumber ??
                              user?.staffNumber ??
                              user?.email ??
                              '',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w400,
                            height: 16 / 12,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDriverModeSwitcher(
      BuildContext context, SessionManager session) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bannerBg = isDark ? const Color(0xFF451A03) : const Color(0xFFFEF3C7);
    final bannerBorder = isDark ? AppTheme.darkSecondary : AppTheme.abuGold;
    final accentColor = isDark ? AppTheme.darkSecondary : AppTheme.abuGreenDark;
    final subtitleColor =
        isDark ? const Color(0xFFFDE68A) : AppTheme.textSecondary;

    return Container(
      padding: const EdgeInsets.all(AppTheme.space12),
      decoration: BoxDecoration(
        color: bannerBg,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        border: Border.all(color: bannerBorder, width: 1.0),
      ),
      child: Row(
        children: [
          Icon(
            Icons.swap_horiz,
            color: accentColor,
            size: 22,
          ),
          const SizedBox(width: AppTheme.space12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Approved Driver Account',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    height: 18 / 13,
                    color: accentColor,
                  ),
                ),
                Text(
                  'You are currently viewing Passenger mode.',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w400,
                    height: 16 / 12,
                    color: subtitleColor,
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () {
              final ok = session.toggleAppMode();
              if (ok) {
                Navigator.of(context).pushReplacementNamed('/driver-home');
              } else if (session.errorMessage != null) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    backgroundColor: AppTheme.statusError,
                    content: Text(session.errorMessage!),
                  ),
                );
              }
            },
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              backgroundColor: Theme.of(context).colorScheme.primary,
              foregroundColor: Theme.of(context).colorScheme.onPrimary,
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.space12,
                vertical: AppTheme.space8,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTheme.radiusSm),
              ),
            ),
            child: const Text(
              'Driver Mode',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCampusSelector(
      BuildContext context, PassengerBookingProvider booking) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final isSamaru = booking.selectedCampus == 'SAMARU';
    final isKongo = booking.selectedCampus == 'KONGO';

    final selectedBg = isDark
        ? AppTheme.darkPrimary.withValues(alpha: 0.15)
        : const Color(0xFFE8F5E9);
    final unselectedBg = Theme.of(context).cardTheme.color ??
        (isDark ? AppTheme.darkSurface : Colors.white);

    final selectedBorder = isDark ? AppTheme.darkPrimary : AppTheme.abuGreen;
    final unselectedBorder =
        isDark ? AppTheme.darkBorder : AppTheme.neutralBorder;

    final selectedText = isDark ? AppTheme.darkPrimary : AppTheme.abuGreenDark;
    final unselectedText = colorScheme.onSurface;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Campus Zone',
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
            Expanded(
              child: OutlinedButton(
                onPressed: () => booking.setCampus('SAMARU'),
                style: OutlinedButton.styleFrom(
                  backgroundColor: isSamaru ? selectedBg : unselectedBg,
                  side: BorderSide(
                    color: isSamaru ? selectedBorder : unselectedBorder,
                    width: isSamaru ? 1.8 : 1.0,
                  ),
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                  ),
                ),
                child: Text(
                  'Samaru Campus',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: isSamaru ? FontWeight.w600 : FontWeight.w400,
                    color: isSamaru ? selectedText : unselectedText,
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppTheme.space12),
            Expanded(
              child: OutlinedButton(
                onPressed: () => booking.setCampus('KONGO'),
                style: OutlinedButton.styleFrom(
                  backgroundColor: isKongo ? selectedBg : unselectedBg,
                  side: BorderSide(
                    color: isKongo ? selectedBorder : unselectedBorder,
                    width: isKongo ? 1.8 : 1.0,
                  ),
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                  ),
                ),
                child: Text(
                  'Kongo Campus',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: isKongo ? FontWeight.w600 : FontWeight.w400,
                    color: isKongo ? selectedText : unselectedText,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
