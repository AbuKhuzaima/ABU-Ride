import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/location/location_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/campus_bounds.dart';
import '../../../data/models/active_ride_model.dart';
import '../../../data/models/driver_navigation_route_model.dart';
import '../../../features/auth/session_manager.dart';
import '../driver_provider.dart';
import 'widgets/driver_active_trip_card.dart';

class DriverNavigationMap extends StatefulWidget {
  final DriverProvider driverProvider;
  final SessionManager sessionManager;
  final bool isActive;

  const DriverNavigationMap({
    super.key,
    required this.driverProvider,
    required this.sessionManager,
    required this.isActive,
  });

  @override
  State<DriverNavigationMap> createState() => _DriverNavigationMapState();
}

class _DriverNavigationMapState extends State<DriverNavigationMap>
    with WidgetsBindingObserver {
  final MapController _mapController = MapController();
  Timer? _locationTimer;
  bool _mapReady = false;
  bool _centeredOnFirstFix = false;
  String? _lastFramedRideState;
  bool _isOpeningNavigation = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.isActive) _scheduleActivation();
  }

  @override
  void didUpdateWidget(covariant DriverNavigationMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isActive && widget.isActive) {
      _scheduleActivation();
    } else if (oldWidget.isActive && !widget.isActive) {
      _locationTimer?.cancel();
      _locationTimer = null;
    }
  }

  void _scheduleActivation() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.isActive) _activateMap();
    });
  }

  void _activateMap() {
    unawaited(widget.driverProvider.refreshMapLocation());
    _locationTimer?.cancel();
    _locationTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (widget.isActive && !widget.driverProvider.isTelemetryActive) {
        unawaited(widget.driverProvider.refreshMapLocation());
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.isActive) {
      unawaited(widget.driverProvider.refreshMapLocation());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _locationTimer?.cancel();
    _mapController.dispose();
    super.dispose();
  }

  LatLng? _ridePoint(RideLandmarkPoint point) {
    final latitude = point.latitude;
    final longitude = point.longitude;
    if (latitude == null ||
        longitude == null ||
        !latitude.isFinite ||
        !longitude.isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180 ||
        (latitude == 0 && longitude == 0)) {
      return null;
    }
    return LatLng(latitude, longitude);
  }

  LatLng? _driverPoint(DriverProvider provider) {
    final point = provider.lastAcquiredLocation;
    if (point == null ||
        !point.isValidCoordinates ||
        (point.latitude == 0 && point.longitude == 0) ||
        point.accuracy > provider.telemetryMaxAccuracyMeters ||
        point.isStale(maxAge: provider.telemetryMaxAge)) {
      return null;
    }
    return LatLng(point.latitude, point.longitude);
  }

  String _campus(DriverProvider provider, RideModel? ride, LatLng? driver) {
    if (ride != null) return ride.campus.toUpperCase();
    if (driver != null) {
      final detected = CampusBounds.determineCampus(
        driver.latitude,
        driver.longitude,
      );
      if (detected != null) return detected;
    }
    final authorized = provider.driverProfile?.authorizedCampuses ?? const [];
    return authorized.isNotEmpty ? authorized.first.toUpperCase() : 'SAMARU';
  }

  void _scheduleMapUpdates(
    DriverProvider provider,
    RideModel? ride,
    LatLng? driverPoint,
  ) {
    if (!widget.isActive) return;
    if (ride != null && (ride.isDriverAssigned || ride.isInProgress)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.isActive) {
          unawaited(provider.refreshNavigationRoute());
        }
      });
    }

    final rideState = ride == null
        ? null
        : '${ride.id}:${ride.status}:${driverPoint != null}';
    if (_mapReady && rideState != _lastFramedRideState) {
      _lastFramedRideState = rideState;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.isActive) _fitVisiblePoints(ride, driverPoint);
      });
    } else if (_mapReady && ride == null && driverPoint != null) {
      if (!_centeredOnFirstFix) {
        _centeredOnFirstFix = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && widget.isActive) {
            _mapController.move(driverPoint, 16);
          }
        });
      }
    }
  }

  List<LatLng> _visiblePoints(RideModel? ride, LatLng? driverPoint) {
    final points = <LatLng>[];
    if (driverPoint != null) points.add(driverPoint);
    if (ride != null) {
      final pickup = _ridePoint(ride.pickup);
      final destination = _ridePoint(ride.destination);
      if (pickup != null) points.add(pickup);
      if (destination != null) points.add(destination);
    }
    return points;
  }

  void _fitVisiblePoints(RideModel? ride, LatLng? driverPoint) {
    if (!_mapReady) return;
    final points = _visiblePoints(ride, driverPoint);
    if (points.isEmpty) return;
    try {
      if (points.length == 1) {
        _mapController.move(points.single, 16);
      } else {
        _mapController.fitCamera(
          CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(points),
            padding: const EdgeInsets.all(88),
            maxZoom: 17,
          ),
        );
      }
    } catch (_) {
      // The map can be disposed while a post-frame camera adjustment is queued.
    }
  }

  Future<void> _openExternalNavigation(LatLng target, String label) async {
    if (_isOpeningNavigation) return;
    setState(() => _isOpeningNavigation = true);
    final uri = Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': '${target.latitude},${target.longitude}',
      'destination_place_id': '',
      'travelmode': 'driving',
    });
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No navigation app could open $label.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No navigation app could open $label.')),
        );
      }
    } finally {
      if (mounted) setState(() => _isOpeningNavigation = false);
    }
  }

  String _formatDistance(int meters) =>
      meters >= 1000 ? '${(meters / 1000).toStringAsFixed(1)} km' : '$meters m';

  String _formatEta(int seconds) {
    final minutes = (seconds / 60).ceil();
    if (minutes < 60) return '$minutes min';
    final hours = minutes ~/ 60;
    final remainder = minutes % 60;
    return remainder == 0 ? '${hours}h' : '${hours}h ${remainder}m';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AnimatedBuilder(
      animation: widget.driverProvider,
      builder: (context, _) {
        final provider = widget.driverProvider;
        final candidateRide = provider.activeRide;
        final ride = provider.hasActiveTrip ? candidateRide : null;
        final driverPoint = _driverPoint(provider);
        final campus = _campus(provider, ride, driverPoint);
        final campusBounds = CampusBounds.forCampus(campus);
        final campusCenter = LatLng(
          campusBounds.defaultCenterLat,
          campusBounds.defaultCenterLng,
        );
        final pickup = ride == null ? null : _ridePoint(ride.pickup);
        final destination = ride == null ? null : _ridePoint(ride.destination);
        final route = ride != null &&
                provider.navigationRoute?.rideId == ride.id &&
                ((ride.isDriverAssigned &&
                        provider.navigationRoute?.target == 'pickup') ||
                    (ride.isInProgress &&
                        provider.navigationRoute?.target == 'destination'))
            ? provider.navigationRoute
            : null;

        _scheduleMapUpdates(provider, ride, driverPoint);

        final markerList = <Marker>[
          if (pickup != null)
            Marker(
              point: pickup,
              width: 132,
              height: 64,
              alignment: Alignment.bottomCenter,
              child: _locationMarker(
                key: const ValueKey('pickup_location_marker'),
                title: 'PICKUP',
                subtitle: ride!.pickup.name,
                icon: Icons.trip_origin,
                color: AppTheme.abuGreen,
                isDark: isDark,
              ),
            ),
          if (destination != null)
            Marker(
              point: destination,
              width: 148,
              height: 64,
              alignment: Alignment.bottomCenter,
              child: _locationMarker(
                key: const ValueKey('destination_location_marker'),
                title: 'DESTINATION',
                subtitle: ride!.destination.name,
                icon: Icons.flag_rounded,
                color: AppTheme.abuGoldDark,
                isDark: isDark,
              ),
            ),
          if (driverPoint != null)
            Marker(
              point: driverPoint,
              width: 112,
              height: 68,
              alignment: Alignment.bottomCenter,
              child: _locationMarker(
                key: const ValueKey('driver_location_marker'),
                title: 'DRIVER',
                subtitle: 'Your position',
                icon: Icons.navigation_rounded,
                color: const Color(0xFF1769AA),
                isDark: isDark,
              ),
            ),
        ];

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                children: [
                  FlutterMap(
                    mapController: _mapController,
                    options: MapOptions(
                      initialCenter: driverPoint ?? campusCenter,
                      initialZoom: driverPoint == null ? 14.5 : 16,
                      interactionOptions: const InteractionOptions(
                        flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                      ),
                      onMapReady: () {
                        _mapReady = true;
                        _fitVisiblePoints(ride, driverPoint);
                      },
                    ),
                    children: [
                      TileLayer(
                        urlTemplate:
                            'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'ng.edu.abu.abu_ride_mobile',
                      ),
                      if (route != null)
                        PolylineLayer(
                          polylines: [
                            Polyline(
                              points: route.points,
                              strokeWidth: 9,
                              color: Colors.black.withValues(alpha: 0.45),
                            ),
                            Polyline(
                              points: route.points,
                              strokeWidth: 5,
                              color: AppTheme.abuGold,
                            ),
                          ],
                        ),
                      MarkerLayer(markers: markerList),
                    ],
                  ),
                  Positioned(
                    left: AppTheme.space12,
                    top: AppTheme.space12,
                    child: _mapBadge(
                      context,
                      ride == null
                          ? '${campusBounds.displayName} • LIVE MAP'
                          : _navigationStatusLabel(ride),
                    ),
                  ),
                  Positioned(
                    right: AppTheme.space12,
                    top: AppTheme.space12,
                    child: Column(
                      children: [
                        _mapControl(
                          context: context,
                          tooltip: 'Recenter on driver',
                          icon: Icons.my_location,
                          enabled: driverPoint != null,
                          onPressed: () {
                            if (driverPoint != null) {
                              _mapController.move(driverPoint, 16);
                            } else {
                              unawaited(provider.refreshMapLocation());
                            }
                          },
                        ),
                        if (ride != null) ...[
                          const SizedBox(height: 8),
                          _mapControl(
                            context: context,
                            tooltip: 'Fit driver, pickup, and destination',
                            icon: Icons.fit_screen,
                            enabled:
                                _visiblePoints(ride, driverPoint).length > 1,
                            onPressed: () =>
                                _fitVisiblePoints(ride, driverPoint),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Positioned(
                    left: AppTheme.space8,
                    bottom: AppTheme.space8,
                    child: _mapBadge(context, '© OpenStreetMap contributors'),
                  ),
                ],
              ),
            ),
            _buildNavigationPanel(
              context,
              provider: provider,
              ride: ride,
              pickup: pickup,
              destination: destination,
              route: route,
            ),
          ],
        );
      },
    );
  }

  Widget _buildNavigationPanel(
    BuildContext context, {
    required DriverProvider provider,
    required RideModel? ride,
    required LatLng? pickup,
    required LatLng? destination,
    required DriverNavigationRoute? route,
  }) {
    final colors = Theme.of(context).colorScheme;
    final target = ride?.isDriverAssigned == true ? pickup : destination;
    final targetName = ride?.isDriverAssigned == true
        ? ride?.pickup.name
        : ride?.destination.name;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 360),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: SizedBox(
          width: MediaQuery.sizeOf(context).width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (ride == null) ...[
                Text(
                  'No active trip',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colors.onSurface,
                      ),
                ),
                const SizedBox(height: 4),
                Text(
                  provider.mapLocationError ??
                      (provider.isAcquiringMapLocation
                          ? 'Getting your current GPS position…'
                          : 'Your campus map is ready. Passenger locations appear only after a ride is assigned.'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (provider.mapLocationError != null) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: provider.isAcquiringMapLocation
                          ? null
                          : () => provider.refreshMapLocation(),
                      icon: const Icon(Icons.my_location),
                      label: const Text('Retry GPS'),
                    ),
                  ),
                  if (provider.mapLocationFailureType ==
                          LocationFailureType.serviceDisabled ||
                      provider.mapLocationFailureType ==
                          LocationFailureType.permissionDeniedForever)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: provider.mapLocationFailureType ==
                                LocationFailureType.serviceDisabled
                            ? provider.openLocationSettings
                            : provider.openAppSettings,
                        child: const Text('Open location settings'),
                      ),
                    ),
                ],
              ] else ...[
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 6,
                  children: [
                    SizedBox(
                      width: MediaQuery.sizeOf(context).width * 0.55,
                      child: Text(
                        ride.isDriverAssigned
                            ? 'Navigate to pickup'
                            : ride.isDriverArrived
                                ? 'You have arrived at pickup'
                                : ride.isInProgress
                                    ? 'Navigate to destination'
                                    : 'Trip navigation',
                        style:
                            Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: colors.onSurface,
                                ),
                      ),
                    ),
                    if (target != null)
                      OutlinedButton.icon(
                        onPressed: _isOpeningNavigation
                            ? null
                            : () => _openExternalNavigation(
                                  target,
                                  targetName ?? 'trip location',
                                ),
                        icon: const Icon(Icons.open_in_new, size: 18),
                        label: const Text('Navigate'),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                _tripLocationRow(
                  context,
                  label: 'Pickup',
                  name: ride.pickup.name,
                  available: pickup != null,
                  color: AppTheme.abuGreen,
                  icon: Icons.trip_origin,
                ),
                const SizedBox(height: 4),
                _tripLocationRow(
                  context,
                  label: 'Destination',
                  name: ride.destination.name,
                  available: destination != null,
                  color: AppTheme.abuGoldDark,
                  icon: Icons.flag_rounded,
                ),
                const SizedBox(height: 6),
                if (route != null)
                  Text(
                    '${_formatDistance(route.distanceMeters)} • ${_formatEta(route.durationSeconds)} by road',
                    key: const ValueKey('navigation_route_metrics'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colors.onSurface,
                        ),
                  )
                else if (ride.isDriverArrived)
                  Text(
                    'Pickup arrival is recorded. Use the existing Start Trip action when the passenger is on board.',
                    style: Theme.of(context).textTheme.bodySmall,
                  )
                else if (provider.isLoadingNavigationRoute)
                  const Row(
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 8),
                      Text('Loading road route…'),
                    ],
                  )
                else
                  Text(
                    provider.navigationError ??
                        (target == null
                            ? 'Location coordinates are unavailable. Road navigation cannot be shown.'
                            : 'Waiting for a current GPS fix to calculate the road route.'),
                    key: const ValueKey('navigation_route_unavailable'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                const SizedBox(height: 8),
                DriverActiveTripCard(
                  activeRide: ride,
                  driverProvider: provider,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _tripLocationRow(
    BuildContext context, {
    required String label,
    required String name,
    required bool available,
    required Color color,
    required IconData icon,
  }) {
    return Row(
      children: [
        Icon(icon, color: color, size: 17),
        const SizedBox(width: 6),
        Text('$label: ', style: const TextStyle(fontWeight: FontWeight.w700)),
        Expanded(
          child: Text(
            available ? name : '$name • map coordinate unavailable',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _locationMarker({
    required Key key,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required bool isDark,
  }) {
    return Semantics(
      label: '$title: $subtitle',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            key: key,
            constraints: const BoxConstraints(maxWidth: 144),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: BoxDecoration(
              color: isDark ? AppTheme.darkSurface : Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: color, width: 2),
              boxShadow: const [
                BoxShadow(
                    color: Colors.black38, blurRadius: 4, offset: Offset(0, 2)),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: color, size: 20),
                const SizedBox(width: 4),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(title,
                          style: const TextStyle(
                              fontSize: 9, fontWeight: FontWeight.w900)),
                      Text(subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 10, fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Icon(Icons.place, color: color, size: 24),
        ],
      ),
    );
  }

  Widget _mapBadge(BuildContext context, String label) => Material(
        color: Theme.of(context).brightness == Brightness.dark
            ? const Color(0xE61E293B)
            : const Color(0xEFFFFFFF),
        elevation: 2,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
          ),
        ),
      );

  Widget _mapControl({
    required BuildContext context,
    required String tooltip,
    required IconData icon,
    required bool enabled,
    required VoidCallback onPressed,
  }) =>
      Material(
        color: Theme.of(context).brightness == Brightness.dark
            ? AppTheme.darkSurface
            : Colors.white,
        elevation: 3,
        shape: const CircleBorder(),
        child: IconButton(
          tooltip: tooltip,
          onPressed: enabled ? onPressed : null,
          icon: Icon(icon),
          color: AppTheme.abuGreen,
          disabledColor: Colors.grey,
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        ),
      );

  String _navigationStatusLabel(RideModel ride) {
    if (ride.isDriverAssigned) return 'TO PICKUP';
    if (ride.isDriverArrived) return 'ARRIVED AT PICKUP';
    if (ride.isInProgress) return 'TO DESTINATION';
    return 'ACTIVE RIDE';
  }
}
