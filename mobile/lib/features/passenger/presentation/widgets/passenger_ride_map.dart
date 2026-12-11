import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../data/models/active_ride_model.dart';
import '../../../../data/models/driver_tracking_model.dart';
import '../../passenger_tracking_provider.dart';

/// Interactive passenger ride-tracking map presenting pickup, destination,
/// and live driver location markers with camera framing, recenter control,
/// connection freshness overlay, and offline fallback.
class PassengerRideMap extends StatefulWidget {
  final RideModel activeRide;
  final double height;

  const PassengerRideMap({
    super.key,
    required this.activeRide,
    this.height = 240.0,
  });

  @override
  State<PassengerRideMap> createState() => _PassengerRideMapState();
}

class _PassengerRideMapState extends State<PassengerRideMap> {
  final MapController _mapController = MapController();
  bool _tileLoadError = false;

  // Default campus fallback coordinates if landmark lacks geographic position (e.g., Senate Building)
  static const double defaultLat = 11.1524;
  static const double defaultLon = 7.6535;

  LatLng get _pickupLatLng => LatLng(
        widget.activeRide.pickup.latitude ?? defaultLat,
        widget.activeRide.pickup.longitude ?? defaultLon,
      );

  LatLng get _destLatLng => LatLng(
        widget.activeRide.destination.latitude ?? defaultLat,
        widget.activeRide.destination.longitude ?? defaultLon,
      );

  LatLngBounds _computeBounds(LatLng? driverPos) {
    final points = <LatLng>[_pickupLatLng, _destLatLng];
    if (driverPos != null) {
      points.add(driverPos);
    }
    return LatLngBounds.fromPoints(points);
  }

  void _recenterMap(LatLng? driverPos) {
    final bounds = _computeBounds(driverPos);
    try {
      _mapController.fitCamera(
        CameraFit.bounds(
          bounds: bounds,
          padding: const EdgeInsets.all(36.0),
          maxZoom: 17.0,
        ),
      );
    } catch (_) {
      // Safely ignore if controller not yet mounted
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;

    PassengerTrackingProvider? trackingProvider;
    try {
      trackingProvider =
          Provider.of<PassengerTrackingProvider>(context, listen: true);
    } catch (_) {
      trackingProvider = null;
    }

    final driverUpdate = trackingProvider?.currentDriverLocation;
    final trackingStatus =
        trackingProvider?.trackingStatus ?? TrackingStatus.unavailable;

    LatLng? driverLatLng;
    if (driverUpdate != null && driverUpdate.isValidCoordinates) {
      driverLatLng = LatLng(driverUpdate.latitude, driverUpdate.longitude);
    }

    final initialCenter = driverLatLng ?? _pickupLatLng;

    return Container(
      height: widget.height,
      decoration: BoxDecoration(
        color: isDark
            ? AppTheme.darkSurfaceVariant
            : AppTheme.neutralSurfaceVariant,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        border: Border.all(
          color: isDark ? AppTheme.darkBorder : AppTheme.neutralBorder,
          width: 1.0,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          // 1. Map Canvas or Offline Fallback
          if (_tileLoadError)
            _buildFallbackView(
                context, isDark, colorScheme, driverLatLng, trackingProvider)
          else
            FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: initialCenter,
                initialZoom: 15.0,
                interactionOptions: const InteractionOptions(
                  flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                ),
                onMapReady: () {
                  _recenterMap(driverLatLng);
                },
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'ng.edu.abu.ride',
                  errorTileCallback: (tile, error, stackTrace) {
                    // Do not crash on transient tile fetch error
                  },
                ),
                MarkerLayer(
                  markers: [
                    // Pickup Marker (Green Pin)
                    Marker(
                      point: _pickupLatLng,
                      width: 36,
                      height: 36,
                      child: _buildPickupMarker(isDark),
                    ),
                    // Destination Marker (Red Pin)
                    Marker(
                      point: _destLatLng,
                      width: 36,
                      height: 36,
                      child: _buildDestinationMarker(isDark),
                    ),
                    // Driver Marker (Only if valid location exists)
                    if (driverLatLng != null)
                      Marker(
                        point: driverLatLng,
                        width: 44,
                        height: 44,
                        child: _buildDriverMarker(
                          isDark: isDark,
                          heading: driverUpdate?.heading,
                          trackingStatus: trackingStatus,
                        ),
                      ),
                  ],
                ),
              ],
            ),

          // 2. OpenStreetMap Attribution Pill (Bottom-Left)
          Positioned(
            left: AppTheme.space8,
            bottom: AppTheme.space8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color:
                    isDark ? const Color(0xCC000000) : const Color(0xCCFFFFFF),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                '© OpenStreetMap contributors',
                style: TextStyle(
                  fontSize: 9,
                  color: isDark ? Colors.white70 : Colors.black87,
                ),
              ),
            ),
          ),

          // 3. Status & Freshness Overlay Badge (Top-Left)
          Positioned(
            top: AppTheme.space8,
            left: AppTheme.space8,
            child: _buildFreshnessBadge(context, isDark, trackingStatus),
          ),

          // 4. Recenter Map FAB (Bottom-Right)
          Positioned(
            right: AppTheme.space8,
            bottom: AppTheme.space8,
            child: Material(
              color: isDark ? AppTheme.darkSurface : AppTheme.neutralSurface,
              elevation: 2,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => _recenterMap(driverLatLng),
                child: Padding(
                  padding: const EdgeInsets.all(AppTheme.space8),
                  child: Icon(
                    Icons.my_location,
                    size: 20,
                    color: isDark ? AppTheme.darkPrimary : AppTheme.abuGreen,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPickupMarker(bool isDark) {
    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.abuGreen,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: const Center(
        child: Icon(
          Icons.trip_origin,
          color: Colors.white,
          size: 18,
        ),
      ),
    );
  }

  Widget _buildDestinationMarker(bool isDark) {
    final errorColor = isDark ? AppTheme.darkStatusError : AppTheme.statusError;
    return Container(
      decoration: BoxDecoration(
        color: errorColor,
        shape: BoxShape.circle,
        boxShadow: const [
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: const Center(
        child: Icon(
          Icons.location_on,
          color: Colors.white,
          size: 20,
        ),
      ),
    );
  }

  Widget _buildDriverMarker({
    required bool isDark,
    required double? heading,
    required TrackingStatus trackingStatus,
  }) {
    Color markerColor;
    switch (trackingStatus) {
      case TrackingStatus.live:
        markerColor = isDark ? AppTheme.darkSecondary : AppTheme.abuGold;
        break;
      case TrackingStatus.delayed:
        markerColor =
            isDark ? AppTheme.darkStatusWarning : AppTheme.statusWarning;
        break;
      case TrackingStatus.stale:
      case TrackingStatus.disconnected:
      case TrackingStatus.unavailable:
        markerColor = Colors.grey;
        break;
    }

    final vehicleIcon = widget.activeRide.vehicleCategory == 'TRICYCLE'
        ? Icons.electric_rickshaw
        : Icons.directions_car;

    Widget markerChild = Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: markerColor,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2.5),
        boxShadow: const [
          BoxShadow(
            color: Color(0x4D000000),
            blurRadius: 5,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Center(
        child: Icon(
          vehicleIcon,
          color: Colors.black87,
          size: 22,
        ),
      ),
    );

    if (heading != null) {
      markerChild = Transform.rotate(
        angle: (heading * math.pi) / 180.0,
        child: markerChild,
      );
    }

    return markerChild;
  }

  Widget _buildFreshnessBadge(
    BuildContext context,
    bool isDark,
    TrackingStatus status,
  ) {
    Color dotColor;
    String label;

    switch (status) {
      case TrackingStatus.live:
        dotColor = isDark ? AppTheme.darkStatusSuccess : AppTheme.statusSuccess;
        label = 'Live • Tracking active';
        break;
      case TrackingStatus.delayed:
        dotColor = isDark ? AppTheme.darkStatusWarning : AppTheme.statusWarning;
        label = 'Delayed • Waiting for GPS';
        break;
      case TrackingStatus.stale:
        dotColor = isDark ? AppTheme.darkStatusWarning : AppTheme.statusWarning;
        label = 'Stale • GPS fix outdated';
        break;
      case TrackingStatus.disconnected:
        dotColor = isDark ? AppTheme.darkStatusError : AppTheme.statusError;
        label = 'Disconnected • Reconnecting...';
        break;
      case TrackingStatus.unavailable:
        dotColor = isDark ? Colors.grey[400]! : Colors.grey[600]!;
        label = widget.activeRide.isRequesting
            ? 'Waiting for driver assignment'
            : 'Locating driver...';
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xEB1E293B) : const Color(0xEBFFFFFF),
        borderRadius: BorderRadius.circular(999),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1F000000),
            blurRadius: 4,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: AppTheme.space8),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: isDark ? AppTheme.darkTextPrimary : AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFallbackView(
    BuildContext context,
    bool isDark,
    ColorScheme colorScheme,
    LatLng? driverPos,
    PassengerTrackingProvider? tracking,
  ) {
    return Container(
      padding: const EdgeInsets.all(AppTheme.space16),
      color:
          isDark ? AppTheme.darkSurfaceVariant : AppTheme.neutralSurfaceVariant,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.map_outlined,
            size: 36,
            color: colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: AppTheme.space8),
          Text(
            'Map view temporarily unavailable',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: AppTheme.space4),
          Text(
            driverPos != null
                ? 'Driver coordinates: ${driverPos.latitude.toStringAsFixed(4)}, ${driverPos.longitude.toStringAsFixed(4)}'
                : 'Waiting for driver telemetry...',
            style: TextStyle(
              fontSize: 11,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppTheme.space8),
          TextButton.icon(
            icon: const Icon(Icons.refresh, size: 16),
            label:
                const Text('Retry map tiles', style: TextStyle(fontSize: 12)),
            onPressed: () {
              setState(() {
                _tileLoadError = false;
              });
            },
          ),
        ],
      ),
    );
  }
}
