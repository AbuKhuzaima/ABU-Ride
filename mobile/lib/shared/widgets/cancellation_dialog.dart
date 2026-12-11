import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

/// Reusable cancellation reason dialog for passengers and drivers.
/// Conforms to ABU Ride safety rules, provides touch targets >= 48dp,
/// and returns the structured reason string upon confirmation.
class CancellationReasonDialog extends StatefulWidget {
  final bool isDriver;

  const CancellationReasonDialog({
    super.key,
    this.isDriver = false,
  });

  /// Present the cancellation dialog and return the confirmed reason, or null if dismissed.
  static Future<String?> show(BuildContext context, {bool isDriver = false}) {
    return showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => CancellationReasonDialog(isDriver: isDriver),
    );
  }

  @override
  State<CancellationReasonDialog> createState() =>
      _CancellationReasonDialogState();
}

class _CancellationReasonDialogState extends State<CancellationReasonDialog> {
  late final List<String> _presetReasons;
  String? _selectedReason;
  final TextEditingController _customReasonController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _presetReasons = widget.isDriver
        ? [
            'Passenger did not show up at pickup',
            'Passenger unreachable via phone',
            'Vehicle technical / mechanical issue',
            'Campus road closed / impassable route',
            'Emergency / operational constraint',
            'Other operational reason',
          ]
        : [
            'Driver taking longer than expected',
            'Driver not moving towards pickup',
            'Plans changed / booked by mistake',
            'Driver requested cancellation',
            'Found alternative campus transit',
            'Other reason',
          ];
    _selectedReason = _presetReasons.first;
  }

  @override
  void dispose() {
    _customReasonController.dispose();
    super.dispose();
  }

  bool get _isOtherSelected =>
      _selectedReason == 'Other reason' ||
      _selectedReason == 'Other operational reason';

  String get _finalReason {
    if (_isOtherSelected && _customReasonController.text.trim().isNotEmpty) {
      return '${_selectedReason!}: ${_customReasonController.text.trim()}';
    }
    return _selectedReason ?? 'Cancelled by user';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;

    return AlertDialog(
      title: Row(
        children: [
          Icon(
            Icons.cancel_outlined,
            color: isDark ? AppTheme.darkStatusError : AppTheme.statusError,
            size: 24,
          ),
          const SizedBox(width: AppTheme.space8),
          Expanded(
            child: Text(
              widget.isDriver ? 'Cancel Assigned Trip' : 'Cancel Ride Request',
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
      contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.isDriver
                  ? 'Please select the reason for cancelling this trip. The ride will return to the dispatch queue for re-assignment.'
                  : 'Please let us know why you need to cancel this ride. There are no cancellation fees.',
              style: TextStyle(
                fontSize: 13,
                color: colorScheme.onSurfaceVariant,
                height: 18 / 13,
              ),
            ),
            const SizedBox(height: AppTheme.space12),
            RadioGroup<String>(
              groupValue: _selectedReason,
              onChanged: (val) {
                if (val != null) {
                  setState(() {
                    _selectedReason = val;
                  });
                }
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _presetReasons.map((reason) {
                  final isSelected = _selectedReason == reason;
                  return InkWell(
                    onTap: () {
                      setState(() {
                        _selectedReason = reason;
                      });
                    },
                    borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 48),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppTheme.space8,
                        vertical: AppTheme.space4,
                      ),
                      child: Row(
                        children: [
                          Radio<String>(
                            value: reason,
                            activeColor: isDark
                                ? AppTheme.darkPrimary
                                : AppTheme.abuGreen,
                          ),
                          const SizedBox(width: AppTheme.space8),
                          Expanded(
                            child: Text(
                              reason,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: isSelected
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: colorScheme.onSurface,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
            if (_isOtherSelected) ...[
              const SizedBox(height: AppTheme.space8),
              TextField(
                controller: _customReasonController,
                maxLength: 120,
                decoration: InputDecoration(
                  hintText: 'Describe reason (optional)',
                  hintStyle: TextStyle(
                    fontSize: 13,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: AppTheme.space12,
                    vertical: AppTheme.space8,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(
            minimumSize: const Size(88, 48),
          ),
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Keep Ride'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            minimumSize: const Size(120, 48),
            backgroundColor:
                isDark ? AppTheme.darkStatusError : AppTheme.statusError,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.of(context).pop(_finalReason),
          child: const Text('Confirm Cancel'),
        ),
      ],
    );
  }
}
