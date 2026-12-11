import 'package:flutter/material.dart';
import '../../../../core/errors/api_exception.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../data/repositories/ride_repository.dart';

/// Modal dialog allowing passengers to rate completed trips (1–5 stars + optional feedback).
/// Conforms to ABU Ride design standards with gold star indicators (#D4AF37)
/// and >= 48dp interactive touch targets.
class RatingDialog extends StatefulWidget {
  final String rideId;
  final IRideRepository rideRepository;
  final String? driverName;

  const RatingDialog({
    super.key,
    required this.rideId,
    required this.rideRepository,
    this.driverName,
  });

  /// Present the rating modal dialog. Returns true if rating was successfully submitted.
  static Future<bool?> show({
    required BuildContext context,
    required String rideId,
    required IRideRepository rideRepository,
    String? driverName,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => RatingDialog(
        rideId: rideId,
        rideRepository: rideRepository,
        driverName: driverName,
      ),
    );
  }

  @override
  State<RatingDialog> createState() => _RatingDialogState();
}

class _RatingDialogState extends State<RatingDialog> {
  int _stars = 5;
  final TextEditingController _feedbackController = TextEditingController();
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void dispose() {
    _feedbackController.dispose();
    super.dispose();
  }

  Future<void> _submitRating() async {
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await widget.rideRepository.submitRating(
        rideId: widget.rideId,
        stars: _stars,
        feedback: _feedbackController.text.trim().isNotEmpty
            ? _feedbackController.text.trim()
            : null,
      );

      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on ApiException catch (e) {
      setState(() {
        _isSubmitting = false;
        _errorMessage = e.message;
      });
    } catch (e) {
      setState(() {
        _isSubmitting = false;
        _errorMessage = 'Failed to submit rating. Please check connection.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;

    return AlertDialog(
      title: const Row(
        children: [
          Icon(
            Icons.star,
            color: AppTheme.abuGold,
            size: 26,
          ),
          SizedBox(width: AppTheme.space8),
          Expanded(
            child: Text(
              'Rate Campus Trip',
              style: TextStyle(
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
              widget.driverName != null
                  ? 'How was your transit experience with ${widget.driverName}?'
                  : 'How was your campus transit experience?',
              style: TextStyle(
                fontSize: 13,
                color: colorScheme.onSurfaceVariant,
                height: 18 / 13,
              ),
            ),
            const SizedBox(height: AppTheme.space16),

            // Interactive 5-Star Rating Row with >= 48dp touch targets
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(5, (index) {
                final starIndex = index + 1;
                final isSelected = starIndex <= _stars;
                return Semantics(
                  button: true,
                  label: '$starIndex Star${starIndex > 1 ? 's' : ''}',
                  child: InkWell(
                    onTap: _isSubmitting
                        ? null
                        : () {
                            setState(() {
                              _stars = starIndex;
                            });
                          },
                    borderRadius: BorderRadius.circular(AppTheme.radiusFull),
                    child: Container(
                      width: 48,
                      height: 48,
                      alignment: Alignment.center,
                      child: Icon(
                        isSelected ? Icons.star : Icons.star_border,
                        color: isSelected
                            ? AppTheme.abuGold
                            : colorScheme.onSurfaceVariant
                                .withValues(alpha: 0.5),
                        size: 32,
                      ),
                    ),
                  ),
                );
              }),
            ),

            Center(
              child: Text(
                _getStarRatingLabel(_stars),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.abuGoldDark,
                ),
              ),
            ),

            const SizedBox(height: AppTheme.space16),

            // Optional Feedback Input
            TextField(
              controller: _feedbackController,
              maxLength: 300,
              maxLines: 3,
              enabled: !_isSubmitting,
              decoration: InputDecoration(
                hintText: 'Share optional feedback about this ride...',
                hintStyle: TextStyle(
                  fontSize: 12,
                  color: colorScheme.onSurfaceVariant,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                ),
                contentPadding: const EdgeInsets.all(AppTheme.space12),
              ),
            ),

            if (_errorMessage != null) ...[
              const SizedBox(height: AppTheme.space8),
              Text(
                _errorMessage!,
                style: TextStyle(
                  fontSize: 12,
                  color:
                      isDark ? AppTheme.darkStatusError : AppTheme.statusError,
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
          onPressed:
              _isSubmitting ? null : () => Navigator.of(context).pop(false),
          child: const Text('Skip'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            minimumSize: const Size(120, 48),
            backgroundColor: isDark ? AppTheme.darkPrimary : AppTheme.abuGreen,
            foregroundColor: Colors.white,
          ),
          onPressed: _isSubmitting ? null : _submitRating,
          child: _isSubmitting
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                  ),
                )
              : const Text('Submit Rating'),
        ),
      ],
    );
  }

  String _getStarRatingLabel(int stars) {
    switch (stars) {
      case 5:
        return 'Excellent — 5 Stars';
      case 4:
        return 'Good — 4 Stars';
      case 3:
        return 'Fair — 3 Stars';
      case 2:
        return 'Poor — 2 Stars';
      case 1:
        return 'Very Poor — 1 Star';
      default:
        return '';
    }
  }
}
