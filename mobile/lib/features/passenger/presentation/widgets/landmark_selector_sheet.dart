import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../data/models/landmark_model.dart';

/// Modal bottom sheet providing searchable landmark selection in Light & Dark modes.
class LandmarkSelectorSheet extends StatefulWidget {
  final String title;
  final String campus;
  final List<LandmarkModel> landmarks;
  final LandmarkModel? selectedLandmark;
  final String? disabledLandmarkId;
  final String? disabledReason;
  final ValueChanged<LandmarkModel> onLandmarkSelected;
  final VoidCallback? onLocateMe;
  final VoidCallback? onChooseOnMap;

  const LandmarkSelectorSheet({
    super.key,
    required this.title,
    required this.campus,
    required this.landmarks,
    this.selectedLandmark,
    this.disabledLandmarkId,
    this.disabledReason,
    required this.onLandmarkSelected,
    this.onLocateMe,
    this.onChooseOnMap,
  });

  static Future<LandmarkModel?> show({
    required BuildContext context,
    required String title,
    required String campus,
    required List<LandmarkModel> landmarks,
    LandmarkModel? selectedLandmark,
    String? disabledLandmarkId,
    String? disabledReason,
    VoidCallback? onLocateMe,
    VoidCallback? onChooseOnMap,
  }) {
    return showModalBottomSheet<LandmarkModel>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => LandmarkSelectorSheet(
        title: title,
        campus: campus,
        landmarks: landmarks,
        selectedLandmark: selectedLandmark,
        disabledLandmarkId: disabledLandmarkId,
        disabledReason: disabledReason,
        onLandmarkSelected: (lm) => Navigator.of(ctx).pop(lm),
        onLocateMe: onLocateMe,
        onChooseOnMap: onChooseOnMap,
      ),
    );
  }

  @override
  State<LandmarkSelectorSheet> createState() => _LandmarkSelectorSheetState();
}

class _LandmarkSelectorSheetState extends State<LandmarkSelectorSheet> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final primaryColor = colorScheme.primary;

    final sheetBg = Theme.of(context).bottomSheetTheme.backgroundColor ??
        (isDark ? AppTheme.darkSurface : Colors.white);
    final dragHandleColor = isDark ? AppTheme.darkBorder : Colors.grey.shade300;

    final filtered = widget.landmarks.where((lm) {
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return lm.name.toLowerCase().contains(q) ||
          lm.code.toLowerCase().contains(q) ||
          (lm.category?.toLowerCase().contains(q) ?? false) ||
          lm.aliases.any((a) => a.toLowerCase().contains(q));
    }).toList();

    return Material(
      color: sheetBg,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: Container(
        height: MediaQuery.of(context).size.height * 0.75,
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Drag handle
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: dragHandleColor,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Header
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          widget.title,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: colorScheme.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: primaryColor.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          widget.campus,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: isDark
                                ? AppTheme.darkPrimary
                                : AppTheme.abuGreenDark,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: 'Close landmark selector',
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Search input
            TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search landmark by name, code, or alias...',
                prefixIcon: Icon(Icons.search, color: primaryColor),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 20),
                        tooltip: 'Clear search query',
                        constraints:
                            const BoxConstraints(minWidth: 48, minHeight: 48),
                        onPressed: () {
                          setState(() {
                            _searchController.clear();
                            _searchQuery = '';
                          });
                        },
                      )
                    : null,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
              onChanged: (val) {
                setState(() {
                  _searchQuery = val.trim();
                });
              },
            ),
            const SizedBox(height: 8),

            // Quick Action Options (Locate Me, Choose on Map)
            if (widget.onLocateMe != null || widget.onChooseOnMap != null) ...[
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    if (widget.onLocateMe != null) ...[
                      ActionChip(
                        avatar: Icon(Icons.my_location,
                            size: 16, color: primaryColor),
                        label: const Text('Locate Me (GPS)'),
                        backgroundColor: isDark
                            ? AppTheme.darkSurfaceVariant
                            : primaryColor.withValues(alpha: 0.1),
                        side: BorderSide(
                          color: isDark
                              ? AppTheme.darkBorder
                              : primaryColor.withValues(alpha: 0.3),
                        ),
                        onPressed: () {
                          Navigator.of(context).pop();
                          widget.onLocateMe!();
                        },
                      ),
                      const SizedBox(width: 8),
                    ],
                    if (widget.onChooseOnMap != null) ...[
                      ActionChip(
                        avatar: Icon(Icons.map, size: 16, color: primaryColor),
                        label: const Text('Choose on Map'),
                        backgroundColor: isDark
                            ? AppTheme.darkSurfaceVariant
                            : primaryColor.withValues(alpha: 0.1),
                        side: BorderSide(
                          color: isDark
                              ? AppTheme.darkBorder
                              : primaryColor.withValues(alpha: 0.3),
                        ),
                        onPressed: () {
                          Navigator.of(context).pop();
                          widget.onChooseOnMap!();
                        },
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],

            // Landmark list
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.search_off,
                            size: 48,
                            color: colorScheme.onSurfaceVariant
                                .withValues(alpha: 0.6),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _searchQuery.isEmpty
                                ? 'No landmarks available for ${widget.campus}.'
                                : 'No landmarks matching "$_searchQuery".',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 14,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          if (_searchQuery.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            OutlinedButton.icon(
                              onPressed: () {
                                setState(() {
                                  _searchController.clear();
                                  _searchQuery = '';
                                });
                              },
                              icon: const Icon(Icons.clear, size: 16),
                              label: const Text('Clear Search'),
                            ),
                          ],
                        ],
                      ),
                    )
                  : ListView.separated(
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final lm = filtered[index];
                        final isSelected = widget.selectedLandmark?.id == lm.id;
                        final isDisabled = widget.disabledLandmarkId == lm.id;

                        final avatarBg = isDisabled
                            ? (isDark
                                ? AppTheme.darkSurfaceVariant
                                : Colors.grey.shade200)
                            : (isSelected
                                ? primaryColor
                                : primaryColor.withValues(alpha: 0.12));
                        final avatarIconColor = isDisabled
                            ? colorScheme.onSurfaceVariant
                                .withValues(alpha: 0.5)
                            : (isSelected
                                ? (isDark
                                    ? AppTheme.darkBackground
                                    : Colors.white)
                                : primaryColor);
                        final titleColor = isDisabled
                            ? colorScheme.onSurfaceVariant
                                .withValues(alpha: 0.5)
                            : (isSelected
                                ? (isDark
                                    ? AppTheme.darkPrimary
                                    : AppTheme.abuGreenDark)
                                : colorScheme.onSurface);

                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: AppTheme.space8,
                            vertical: 2,
                          ),
                          leading: CircleAvatar(
                            radius: 18,
                            backgroundColor: avatarBg,
                            child: Icon(
                              isDisabled ? Icons.block : Icons.place,
                              size: 18,
                              color: avatarIconColor,
                            ),
                          ),
                          title: Text(
                            lm.name,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: isSelected
                                  ? FontWeight.bold
                                  : FontWeight.w500,
                              color: titleColor,
                            ),
                          ),
                          subtitle: Builder(
                            builder: (context) {
                              if (isDisabled) {
                                return Text(
                                  '${lm.code} • (${widget.disabledReason ?? "Currently selected in route"})',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: isDark
                                        ? AppTheme.darkStatusWarning
                                        : AppTheme.statusWarningText,
                                  ),
                                );
                              }

                              String? matchedAlias;
                              if (_searchQuery.isNotEmpty) {
                                final q = _searchQuery.toLowerCase();
                                if (!lm.name.toLowerCase().contains(q) &&
                                    !lm.code.toLowerCase().contains(q)) {
                                  for (final a in lm.aliases) {
                                    if (a.toLowerCase().contains(q)) {
                                      matchedAlias = a;
                                      break;
                                    }
                                  }
                                }
                              }

                              final parts = <String>[lm.code];
                              if (lm.category != null &&
                                  lm.category!.isNotEmpty) {
                                parts.add(lm.category!);
                              }
                              if (matchedAlias != null) {
                                parts.add('alias: "$matchedAlias"');
                              }

                              return Text(
                                parts.join(' • '),
                                style: TextStyle(
                                  fontSize: 11,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              );
                            },
                          ),
                          trailing: isSelected
                              ? Icon(Icons.check_circle,
                                  color: primaryColor, size: 20)
                              : (isDisabled
                                  ? Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isDark
                                            ? AppTheme
                                                .darkStatusWarningContainer
                                            : const Color(0xFFFEF3C7),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        widget.disabledReason ?? 'Selected',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          color: isDark
                                              ? AppTheme.darkStatusWarning
                                              : AppTheme.statusWarningText,
                                        ),
                                      ),
                                    )
                                  : null),
                          onTap: isDisabled
                              ? () {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'Cannot select ${lm.name} for both pickup and destination. Use Swap on the route card to switch them.',
                                      ),
                                      duration: const Duration(seconds: 2),
                                    ),
                                  );
                                }
                              : () => widget.onLandmarkSelected(lm),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
