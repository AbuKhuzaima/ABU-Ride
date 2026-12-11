import 'dart:math';

/// Utility generating cryptographically secure idempotency keys
/// satisfying ABU Ride backend requirements (16–128 printable ASCII characters).
class IdempotencyUtils {
  IdempotencyUtils._();

  static final Random _secureRandom = Random.secure();

  /// Generates a cryptographically secure 32-character hexadecimal idempotency token.
  /// Formatted as `abu_idemp_<32-hex-chars>` (length: 42 characters).
  static String generateKey() {
    final bytes = List<int>.generate(16, (_) => _secureRandom.nextInt(256));
    final hexBuffer = StringBuffer('abu_idemp_');
    for (final b in bytes) {
      hexBuffer.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return hexBuffer.toString();
  }
}
