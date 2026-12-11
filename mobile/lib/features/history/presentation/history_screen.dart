import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/errors/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/active_ride_model.dart';
import '../../../data/repositories/ride_repository.dart';
import '../../../shared/widgets/abu_app_bar.dart';
import '../../../shared/widgets/empty_state.dart';
import '../../../shared/widgets/loading_indicator.dart';
import '../../../shared/widgets/status_badge.dart';
import '../../auth/session_manager.dart';
import 'widgets/rating_dialog.dart';
import 'widgets/trip_detail_sheet.dart';

/// Screen presenting historical passenger rides and driver trips.
/// Includes role-aware filtering, pagination/refresh, responsive empty/loading/error
/// states, detailed trip sheets, and post-trip rating triggers.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  bool _isLoading = true;
  String? _errorMessage;
  List<RideModel> _rides = [];

  // Filter state
  String _selectedRole = 'PASSENGER'; // 'PASSENGER' or 'DRIVER'
  String _statusFilter = 'ALL'; // 'ALL', 'COMPLETED', 'CANCELLED'

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final session = Provider.of<SessionManager>(context, listen: false);
      if (session.isInDriverMode) {
        setState(() {
          _selectedRole = 'DRIVER';
        });
      }
      _fetchHistory();
    });
  }

  Future<void> _fetchHistory({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    final rideRepo = Provider.of<IRideRepository>(context, listen: false);

    try {
      final list = await rideRepo.getRideHistory(
        role: _selectedRole,
        limit: 50,
      );

      if (mounted) {
        setState(() {
          _rides = list;
          _isLoading = false;
          _errorMessage = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage =
              'Unable to load trip history. Please check connection.';
        });
      }
    }
  }

  List<RideModel> get _filteredRides {
    if (_statusFilter == 'ALL') return _rides;
    return _rides
        .where((r) => r.status.toUpperCase() == _statusFilter)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final session = Provider.of<SessionManager>(context);
    final canToggleRole = session.isDriverRole;

    return Scaffold(
      appBar: AbuAppBar(
        title:
            _selectedRole == 'DRIVER' ? 'Driver Trip History' : 'Ride History',
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh History',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () => _fetchHistory(),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Role switcher tabs (If user has DRIVER accreditation)
            if (canToggleRole) _buildRoleToggle(context, isDark, colorScheme),

            // Status filter chips (All, Completed, Cancelled)
            _buildStatusFilters(context, isDark, colorScheme),

            // Main Content Area
            Expanded(
              child: RefreshIndicator(
                color: isDark ? AppTheme.darkPrimary : AppTheme.abuGreen,
                onRefresh: () => _fetchHistory(silent: true),
                child: _buildBody(context, isDark, colorScheme),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRoleToggle(
      BuildContext context, bool isDark, ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: SegmentedButton<String>(
        segments: const [
          ButtonSegment(
            value: 'PASSENGER',
            label: Text('Passenger Rides'),
            icon: Icon(Icons.person_outline, size: 18),
          ),
          ButtonSegment(
            value: 'DRIVER',
            label: Text('Driver Trips'),
            icon: Icon(Icons.drive_eta, size: 18),
          ),
        ],
        selected: {_selectedRole},
        onSelectionChanged: (set) {
          if (set.isNotEmpty && set.first != _selectedRole) {
            setState(() {
              _selectedRole = set.first;
            });
            _fetchHistory();
          }
        },
      ),
    );
  }

  Widget _buildStatusFilters(
      BuildContext context, bool isDark, ColorScheme colorScheme) {
    final filters = [
      {'label': 'All Trips', 'value': 'ALL'},
      {'label': 'Completed', 'value': 'COMPLETED'},
      {'label': 'Cancelled', 'value': 'CANCELLED'},
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: filters.map((f) {
          final isSelected = _statusFilter == f['value'];
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilterChip(
              label: Text(
                f['label']!,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              selected: isSelected,
              selectedColor: isDark
                  ? AppTheme.darkPrimary.withValues(alpha: 0.2)
                  : AppTheme.abuGreen.withValues(alpha: 0.15),
              checkmarkColor: isDark ? AppTheme.darkPrimary : AppTheme.abuGreen,
              onSelected: (val) {
                setState(() {
                  _statusFilter = f['value']!;
                });
              },
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildBody(
      BuildContext context, bool isDark, ColorScheme colorScheme) {
    if (_isLoading) {
      return const Center(
        child: LoadingIndicator(message: 'Loading transit history...'),
      );
    }

    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppTheme.space24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_off,
                size: 48,
                color: isDark ? AppTheme.darkStatusError : AppTheme.statusError,
              ),
              const SizedBox(height: AppTheme.space12),
              Text(
                'Failed to load history',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: AppTheme.space8),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppTheme.space16),
              ElevatedButton.icon(
                onPressed: () => _fetchHistory(),
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Try Again'),
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(120, 48),
                  backgroundColor:
                      isDark ? AppTheme.darkPrimary : AppTheme.abuGreen,
                  foregroundColor: Colors.white,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final filtered = _filteredRides;

    if (filtered.isEmpty) {
      return EmptyState(
        icon: Icons.history,
        title: _statusFilter == 'ALL'
            ? 'No Ride History'
            : 'No $_statusFilter Trips',
        message: _selectedRole == 'PASSENGER'
            ? 'You have not completed any rides under this filter.'
            : 'No driver trips recorded under this filter.',
        actionLabel: 'Refresh',
        onActionPressed: () => _fetchHistory(),
      );
    }

    final rideRepo = Provider.of<IRideRepository>(context, listen: false);
    final isPassenger = _selectedRole == 'PASSENGER';

    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      itemCount: filtered.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (ctx, index) {
        final ride = filtered[index];
        return _buildTripCard(
          context: ctx,
          ride: ride,
          isPassenger: isPassenger,
          rideRepo: rideRepo,
          isDark: isDark,
          colorScheme: colorScheme,
        );
      },
    );
  }

  Widget _buildTripCard({
    required BuildContext context,
    required RideModel ride,
    required bool isPassenger,
    required IRideRepository rideRepo,
    required bool isDark,
    required ColorScheme colorScheme,
  }) {
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.neutralBorder;
    final rideCode = ride.rideCode ??
        (ride.id.length >= 8
            ? ride.id.substring(0, 8).toUpperCase()
            : ride.id.toUpperCase());

    final isCompleted = ride.status.toUpperCase() == 'COMPLETED';

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        side: BorderSide(color: borderColor, width: 1.0),
      ),
      child: InkWell(
        onTap: () {
          TripDetailSheet.show(
            context: context,
            ride: ride,
            isPassenger: isPassenger,
            rideRepository: rideRepo,
            onRatingSubmitted: () => _fetchHistory(silent: true),
          );
        },
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        child: Padding(
          padding: const EdgeInsets.all(AppTheme.space12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top Row: Code, Date & Status
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Text(
                        '#$rideCode',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: isDark
                              ? AppTheme.darkPrimary
                              : AppTheme.abuGreenDark,
                        ),
                      ),
                      const SizedBox(width: AppTheme.space8),
                      Text(
                        _formatShortDate(ride.createdAt),
                        style: TextStyle(
                          fontSize: 11,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  StatusBadge.rideStatus(ride.status),
                ],
              ),
              const Divider(height: AppTheme.space12),

              // Route Row
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.trip_origin,
                              size: 14,
                              color: AppTheme.abuGreen,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                ride.pickup.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: colorScheme.onSurface,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(
                              Icons.location_on,
                              size: 14,
                              color: isDark
                                  ? AppTheme.darkStatusError
                                  : AppTheme.statusError,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                ride.destination.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: colorScheme.onSurface,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  // Fare
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '₦${ride.fare.toStringAsFixed(0)}',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      Text(
                        ride.vehicleCategory,
                        style: TextStyle(
                          fontSize: 10,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),

              // Bottom Info: Rating or review action
              if (ride.hasRating) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.star, size: 14, color: AppTheme.abuGold),
                    const SizedBox(width: 4),
                    Text(
                      '${ride.ratingStars} / 5',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.abuGoldDark,
                      ),
                    ),
                    if (ride.ratingFeedback != null &&
                        ride.ratingFeedback!.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '"${ride.ratingFeedback!}"',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontStyle: FontStyle.italic,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ] else if (isPassenger && isCompleted) ...[
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    InkWell(
                      onTap: () {
                        RatingDialog.show(
                          context: context,
                          rideId: ride.id,
                          rideRepository: rideRepo,
                          driverName: ride.driverName,
                        ).then((ok) {
                          if (ok == true) _fetchHistory(silent: true);
                        });
                      },
                      borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.abuGold.withValues(alpha: 0.15),
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusSm),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.star_outline,
                                size: 14, color: AppTheme.abuGoldDark),
                            SizedBox(width: 4),
                            Text(
                              'Rate Driver',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.abuGoldDark,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String _formatShortDate(DateTime? dt) {
    if (dt == null) return '';
    final local = dt.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$day/$month $hour:$minute';
  }
}
