import 'package:flutter/material.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../data/models/landmark_model.dart';
import 'landmark_selector_sheet.dart';

/// Consolidated wayfinding route card for selecting origin and destination
/// landmarks with a clear vertical timeline path and 48dp minimum tap targets.
class LandmarkRouteCard extends StatelessWidget {
  final String campus;
  final List<LandmarkModel> availableLandmarks;
  final LandmarkModel? pickupLandmark;
  final LandmarkModel? destinationLandmark;
  final ValueChanged<LandmarkModel> onPickupSelected;
  final ValueChanged<LandmarkModel> onDestinationSelected;
  final VoidCallback? onSwapLandmarks;
  final VoidCallback? onClearPickup;
  final VoidCallback? onClearDestination;
  final VoidCallback? onLocateMe;
  final VoidCallback? onPickPickupOnMap;
  final VoidCallback? onPickDestinationOnMap;
  final bool isLocatingMe;

  const LandmarkRouteCard({
    super.key,
    required this.campus,
    required this.availableLandmarks,
    required this.pickupLandmark,
    required this.destinationLandmark,
    required this.onPickupSelected,
    required this.onDestinationSelected,
    this.onSwapLandmarks,
    this.onClearPickup,
    this.onClearDestination,
    this.onLocateMe,
    this.onPickPickupOnMap,
    this.onPickDestinationOnMap,
    this.isLocatingMe = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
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
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Wayfinding Indicator Column (Green circle -> line -> Red marker)
              _buildTimelineIndicator(context),
              const SizedBox(width: AppTheme.space12),

              // Interactive Landmark Selectors Column
              Expanded(
                child: Column(
                  children: [
                    // Pickup Landmark Selector
                    _buildLandmarkSelectorItem(
                      context: context,
                      label: 'PICKUP LOCATION',
                      hint: 'Tap to choose pickup landmark',
                      landmark: pickupLandmark,
                      isPickup: true,
                      onClear: onClearPickup,
                    ),

                    const Divider(height: AppTheme.space16),

                    // Destination Landmark Selector
                    _buildLandmarkSelectorItem(
                      context: context,
                      label: 'DESTINATION LOCATION',
                      hint: 'Tap to choose destination landmark',
                      landmark: destinationLandmark,
                      isPickup: false,
                      onClear: onClearDestination,
                    ),
                  ],
                ),
              ),

              // Swap Action Button (if supported)
              if (onSwapLandmarks != null) ...[
                const SizedBox(width: AppTheme.space8),
                Center(
                  child: Semantics(
                    label: 'Swap pickup and destination locations',
                    button: true,
                    child: IconButton(
                      icon: const Icon(Icons.swap_vert),
                      tooltip: 'Swap pickup and destination',
                      constraints:
                          const BoxConstraints(minWidth: 48, minHeight: 48),
                      onPressed: (pickupLandmark != null ||
                              destinationLandmark != null)
                          ? onSwapLandmarks
                          : null,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTimelineIndicator(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryColor = Theme.of(context).colorScheme.primary;
    final surfaceColor = Theme.of(context).colorScheme.surface;
    final dividerColor = isDark ? AppTheme.darkBorder : AppTheme.neutralBorder;
    final errorColor = isDark ? AppTheme.darkStatusError : AppTheme.statusError;

    return SizedBox(
      width: 24,
      child: Column(
        children: [
          const SizedBox(height: 14),
          // Origin Circle (Brand Green)
          Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: primaryColor,
              border: Border.all(color: surfaceColor, width: 2),
              boxShadow: [
                BoxShadow(
                  color: primaryColor.withValues(alpha: 0.25),
                  blurRadius: 4,
                ),
              ],
            ),
          ),
          // Vertical Connecting Line
          Expanded(
            child: Container(
              width: 2,
              margin: const EdgeInsets.symmetric(vertical: 4),
              color: dividerColor,
            ),
          ),
          // Destination Pin Marker (Red)
          Icon(
            Icons.location_on,
            size: 18,
            color: errorColor,
          ),
          const SizedBox(height: 14),
        ],
      ),
    );
  }

  Widget _buildLandmarkSelectorItem({
    required BuildContext context,
    required String label,
    required String hint,
    required LandmarkModel? landmark,
    required bool isPickup,
    VoidCallback? onClear,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;

    return Semantics(
      label:
          '${isPickup ? "Pickup" : "Destination"} location: ${landmark?.name ?? "not selected"}. Tap to select.',
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        onTap: () async {
          final lm = await LandmarkSelectorSheet.show(
            context: context,
            title: isPickup
                ? 'Select Pickup Landmark'
                : 'Select Destination Landmark',
            campus: campus,
            landmarks: availableLandmarks,
            selectedLandmark: landmark,
            disabledLandmarkId:
                isPickup ? destinationLandmark?.id : pickupLandmark?.id,
            disabledReason: isPickup ? 'Current destination' : 'Current pickup',
            onLocateMe: isPickup ? onLocateMe : null,
            onChooseOnMap:
                isPickup ? onPickPickupOnMap : onPickDestinationOnMap,
          );
          if (lm != null) {
            if (isPickup) {
              onPickupSelected(lm);
            } else {
              onDestinationSelected(lm);
            }
          }
        },
        child: Container(
          constraints: const BoxConstraints(minHeight: 48.0),
          padding: const EdgeInsets.symmetric(
            horizontal: AppTheme.space12,
            vertical: AppTheme.space8,
          ),
          decoration: BoxDecoration(
            color: landmark != null
                ? (isDark
                    ? AppTheme.darkSurfaceVariant.withValues(alpha: 0.6)
                    : AppTheme.neutralSurfaceVariant.withValues(alpha: 0.5))
                : Colors.transparent,
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        height: 16 / 12,
                        color: colorScheme.onSurfaceVariant,
                        letterSpacing: 0.3,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        if (landmark?.category == 'CUSTOM_PIN') ...[
                          Container(
                            margin: const EdgeInsets.only(right: 6),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color:
                                  colorScheme.primary.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              'PIN',
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                                color: colorScheme.primary,
                              ),
                            ),
                          ),
                        ],
                        Expanded(
                          child: Text(
                            landmark?.name ?? hint,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: landmark != null
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              height: 20 / 14,
                              color: landmark != null
                                  ? colorScheme.onSurface
                                  : colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (landmark != null && onClear != null)
                Semantics(
                  label:
                      'Clear ${isPickup ? "pickup" : "destination"} location',
                  button: true,
                  child: IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    tooltip: 'Clear location',
                    constraints:
                        const BoxConstraints(minWidth: 48, minHeight: 48),
                    onPressed: onClear,
                  ),
                )
              else if (isPickup && onLocateMe != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isLocatingMe)
                      const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      IconButton(
                        icon: const Icon(Icons.my_location, size: 18),
                        tooltip: 'Locate Me (GPS)',
                        constraints:
                            const BoxConstraints(minWidth: 40, minHeight: 48),
                        onPressed: onLocateMe,
                      ),
                    if (onPickPickupOnMap != null)
                      IconButton(
                        icon: const Icon(Icons.map_outlined, size: 18),
                        tooltip: 'Choose on Map',
                        constraints:
                            const BoxConstraints(minWidth: 40, minHeight: 48),
                        onPressed: onPickPickupOnMap,
                      ),
                  ],
                )
              else if (!isPickup && onPickDestinationOnMap != null)
                IconButton(
                  icon: const Icon(Icons.map_outlined, size: 18),
                  tooltip: 'Choose on Map',
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: onPickDestinationOnMap,
                )
              else
                Icon(
                  Icons.unfold_more,
                  size: 20,
                  color: colorScheme.onSurfaceVariant,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
