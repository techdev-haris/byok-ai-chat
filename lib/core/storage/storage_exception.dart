/// Typed exception thrown by the secure key storage layer.
///
/// Security: [message] and [toString] must never contain raw API key values.
class SecureStorageException implements Exception {
  /// Creates a [SecureStorageException] with a descriptive [message],
  /// an optional underlying [cause], and an optional [stackTrace].
  const SecureStorageException(
    this.message, {
    this.cause,
    this.stackTrace,
  });

  /// Human-readable description of the secure storage failure.
  final String message;

  /// Underlying error object, if any (for example, `PlatformException`).
  final Object? cause;

  /// Stack trace captured when the failure occurred, if available.
  final StackTrace? stackTrace;

  @override
  String toString() {
    final Object? underlyingCause = cause;
    if (underlyingCause == null) {
      return 'SecureStorageException: $message';
    }
    return 'SecureStorageException: $message '
        '(causeType: ${underlyingCause.runtimeType})';
  }
}
