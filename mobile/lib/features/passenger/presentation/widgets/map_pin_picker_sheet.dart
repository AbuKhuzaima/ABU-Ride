import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/campus_bounds.dart';
import '../../../../shared/widgets/abu_button.dart';

/// Result object returned when a user confirms a custom map pin.
class MapPinResult {
  final double latitude;
  final double longitude;
  final String name;
  final String? instructions;

  const MapPinResult({
    required this.latitude,
    required this.longitude,
    required this.name,
    this.instructions,
  });
}

/// Interactive map modal for selecting custom pickup or destination pins on campus.
/// Enforces campus boundary limits, minimum distance requirements, and custom notes.
class MapPinPickerSheet extends StatefulWidget {
  final String title;
  final String campus;
  final bool isPickup;
  final LatLng? initialLocation;
  final LatLng?
      counterpartLocation; // pickup if picking dest, or dest if picking pickup
  final String? counterpartLabel;

  const MapPinPickerSheet({
    super.key,
    required this.title,
    required this.campus,
    required this.isPickup,
    this.initialLocation,
    this.counterpartLocation,
    this.counterpartLabel,
  });

  static Future<MapPinResult?> show({
    required BuildContext context,
    required String title,
    required String campus,
    required bool isPickup,
    LatLng? initialLocation,
    LatLng? counterpartLocation,
    String? counterpartLabel,
  }) {
    return showModalBottomSheet<MapPinResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      enableDrag: false,
      builder: (ctx) => MapPinPickerSheet(
        title: title,
        campus: campus,
        isPickup: isPickup,
        initialLocation: initialLocation,
        counterpartLocation: counterpartLocation,
        counterpartLabel: counterpartLabel,
      ),
    );
  }

  @override
  State<MapPinPickerSheet> createState() => _MapPinPickerSheetState();
}

class _MapPinPickerSheetState extends State<MapPinPickerSheet> {
  late final MapController _mapController;
  late LatLng _selectedCenter;
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _instructionsController = TextEditingController();

  late CampusBoundBox _campusBox;
  bool _isWithinBounds = true;
  bool _isWithinPolygon = true;
  bool _isDistanceValid = true;
  double _distanceFromCounterpart = 0.0;

  @override
  void initState() {
    super.initState();
    _mapController = MapController();
    _campusBox = CampusBounds.forCampus(widget.campus);

    _selectedCenter = widget.initialLocation ??
        LatLng(_campusBox.defaultCenterLat, _campusBox.defaultCenterLng);

    _nameController.text =
        widget.isPickup ? 'Custom Pickup Pin' : 'Custom Destination Pin';
    _validatePosition(_selectedCenter);
  }

  @override
  void dispose() {
    _mapController.dispose();
    _nameController.dispose();
    _instructionsController.dispose();
    super.dispose();
  }

  void _validatePosition(LatLng pos) {
    final withinBox = _campusBox.contains(pos.latitude, pos.longitude);
    final withinPoly = CampusBounds.isWithinPolygon(
        pos.latitude, pos.longitude, widget.campus);

    bool distOk = true;
    double dist = 0.0;
    if (widget.counterpartLocation != null) {
      dist = CampusBounds.distanceMeters(
        pos.latitude,
        pos.longitude,
        widget.counterpartLocation!.latitude,
        widget.counterpartLocation!.longitude,
      );
      if (dist < 50.0) {
        distOk = false;
      }
    }

    setState(() {
      _selectedCenter = pos;
      _isWithinBounds = withinBox;
      _isWithinPolygon = withinPoly;
      _isDistanceValid = distOk;
      _distanceFromCounterpart = dist;
    });
  }

  void _onPositionChanged(MapCamera camera, bool hasGesture) {
    if (hasGesture) {
      _validatePosition(camera.center);
    }
  }

  void _recenterOnCampus() {
    final target =
        LatLng(_campusBox.defaultCenterLat, _campusBox.defaultCenterLng);
    _mapController.move(target, 16.0);
    _validatePosition(target);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final primaryColor = colorScheme.primary;

    final sheetBg = isDark ? AppTheme.darkSurface : Colors.white;
    final canConfirm = _isWithinBounds && _isDistanceValid;

    return Container(
      height: MediaQuery.of(context).size.height * 0.90,
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Drag handle and top title bar
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            widget.isPickup
                                ? Icons.trip_origin
                                : Icons.location_on,
                            size: 20,
                            color: widget.isPickup
                                ? primaryColor
                                : (isDark
                                    ? AppTheme.darkStatusError
                                    : AppTheme.statusError),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              widget.title,
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                                color: colorScheme.onSurface,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${widget.campus} Campus — Move map to position center pin',
                        style: TextStyle(
                          fontSize: 12,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: 'Close map selector',
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),

          // Interactive Map Area
          Expanded(
            child: Stack(
              alignment: Alignment.center,
              children: [
                FlutterMap(
                  mapController: _mapController,
                  options: MapOptions(
                    initialCenter: _selectedCenter,
                    initialZoom: 16.0,
                    minZoom: 13.0,
                    maxZoom: 18.0,
                    interactionOptions: const InteractionOptions(
                      flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                    ),
                    onPositionChanged: _onPositionChanged,
                  ),
                  children: [
                    TileLayer(
                      urlTemplate:
                          'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'ng.edu.abu.ride',
                    ),
                    // Campus service area perimeter polygon
                    PolygonLayer(
                      polygons: [
                        Polygon(
                          points: CampusBounds.polygonForCampus(widget.campus)
                              .vertices
                              .map((v) => LatLng(v.latitude, v.longitude))
                              .toList(),
                          color: primaryColor.withValues(alpha: 0.08),
                          borderColor: primaryColor.withValues(alpha: 0.65),
                          borderStrokeWidth: 2.0,
                        ),
                      ],
                    ),
                    // If counterpart location exists, show it as a reference marker
                    if (widget.counterpartLocation != null)
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: widget.counterpartLocation!,
                            width: 36,
                            height: 36,
                            child: Container(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: widget.isPickup
                                    ? (isDark
                                        ? AppTheme.darkStatusError
                                        : AppTheme.statusError)
                                    : primaryColor,
                                border:
                                    Border.all(color: Colors.white, width: 2),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Colors.black26,
                                    blurRadius: 4,
                                    offset: Offset(0, 2),
                                  ),
                                ],
                              ),
                              child: Icon(
                                widget.isPickup
                                    ? Icons.location_on
                                    : Icons.trip_origin,
                                color: Colors.white,
                                size: 18,
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),

                // Center crosshair pin
                IgnorePointer(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.black87,
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: const [
                            BoxShadow(color: Colors.black26, blurRadius: 4),
                          ],
                        ),
                        child: Text(
                          widget.isPickup
                              ? 'Pickup Location'
                              : 'Destination Location',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Icon(
                        Icons.location_pin,
                        size: 42,
                        color: !_isWithinBounds
                            ? Colors.grey.shade600
                            : (!_isWithinPolygon
                                ? (isDark
                                    ? AppTheme.darkStatusWarning
                                    : AppTheme.statusWarning)
                                : (widget.isPickup
                                    ? primaryColor
                                    : (isDark
                                        ? AppTheme.darkStatusError
                                        : AppTheme.statusError))),
                      ),
                      Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: Colors.black45,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(height: 32),
                    ],
                  ),
                ),

                // Recenter button
                Positioned(
                  top: 12,
                  right: 12,
                  child: FloatingActionButton.small(
                    heroTag: 'map_recenter_fab',
                    backgroundColor: sheetBg,
                    foregroundColor: primaryColor,
                    tooltip: 'Recenter on Campus',
                    onPressed: _recenterOnCampus,
                    child: const Icon(Icons.my_location),
                  ),
                ),
              ],
            ),
          ),

          // Bottom details and confirmation sheet
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            decoration: BoxDecoration(
              color: sheetBg,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 8,
                  offset: const Offset(0, -2),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Boundary and distance status pills
                if (!_isWithinBounds)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppTheme.darkStatusErrorContainer
                          : const Color(0xFFFEE2E2),
                      borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                      border: Border.all(
                        color: isDark
                            ? AppTheme.darkStatusError
                            : AppTheme.statusError,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          size: 16,
                          color: isDark
                              ? AppTheme.darkStatusError
                              : AppTheme.statusErrorText,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Selected point is outside ${widget.campus} campus boundary.',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: isDark
                                  ? AppTheme.darkStatusError
                                  : AppTheme.statusErrorText,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else if (!_isWithinPolygon)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppTheme.darkStatusWarningContainer
                          : const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                      border: Border.all(
                        color: isDark
                            ? AppTheme.darkStatusWarning
                            : AppTheme.statusWarningText,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.info_outline,
                          size: 16,
                          color: isDark
                              ? AppTheme.darkStatusWarning
                              : AppTheme.statusWarningText,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Near Campus Perimeter — Ensure driver road access to this pin.',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: isDark
                                  ? AppTheme.darkStatusWarning
                                  : AppTheme.statusWarningText,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else if (!_isDistanceValid)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppTheme.darkStatusWarningContainer
                          : const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                      border: Border.all(
                        color: isDark
                            ? AppTheme.darkStatusWarning
                            : AppTheme.statusWarningText,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.straighten,
                          size: 16,
                          color: isDark
                              ? AppTheme.darkStatusWarning
                              : AppTheme.statusWarningText,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Too close (${_distanceFromCounterpart.toStringAsFixed(0)}m). Must be at least 50m from ${widget.counterpartLabel ?? "counterpart"}.',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: isDark
                                  ? AppTheme.darkStatusWarning
                                  : AppTheme.statusWarningText,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppTheme.darkSurfaceVariant
                          : const Color(0xFFF0FDF4),
                      borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.check_circle,
                                size: 14, color: primaryColor),
                            const SizedBox(width: 6),
                            Text(
                              'Within ${_campusBox.displayName}',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: primaryColor,
                              ),
                            ),
                          ],
                        ),
                        Text(
                          '${_selectedCenter.latitude.toStringAsFixed(5)}, ${_selectedCenter.longitude.toStringAsFixed(5)}',
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),

                // Name input
                TextField(
                  controller: _nameController,
                  decoration: InputDecoration(
                    labelText: widget.isPickup
                        ? 'Pickup Point Label'
                        : 'Destination Point Label',
                    hintText: widget.isPickup
                        ? 'e.g. Near Faculty of Arts'
                        : 'e.g. Staff Quarters Gate',
                    prefixIcon: const Icon(Icons.edit_location_alt, size: 18),
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),

                // Pickup instructions (if picking pickup)
                if (widget.isPickup) ...[
                  TextField(
                    controller: _instructionsController,
                    decoration: const InputDecoration(
                      labelText: 'Pickup Instructions for Driver (optional)',
                      hintText: 'e.g. Standing opposite the main hall entrance',
                      prefixIcon: Icon(Icons.note_alt_outlined, size: 18),
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                ] else
                  const SizedBox(height: 8),

                // Confirm Action Button
                AbuButton(
                  label: canConfirm
                      ? 'Confirm Map Pin'
                      : 'Invalid Location (Move Map)',
                  icon: Icons.check,
                  onPressed: canConfirm
                      ? () {
                          final name = _nameController.text.trim().isNotEmpty
                              ? _nameController.text.trim()
                              : (widget.isPickup
                                  ? 'Custom Pickup Pin'
                                  : 'Custom Destination Pin');
                          final instr = widget.isPickup &&
                                  _instructionsController.text.trim().isNotEmpty
                              ? _instructionsController.text.trim()
                              : null;

                          Navigator.of(context).pop(
                            MapPinResult(
                              latitude: _selectedCenter.latitude,
                              longitude: _selectedCenter.longitude,
                              name: name,
                              instructions: instr,
                            ),
                          );
                        }
                      : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
