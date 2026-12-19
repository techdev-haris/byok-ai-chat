/// Typed exception thrown by the local SQLite database layer.
class AppDatabaseException implements Exception {
  /// Creates an [AppDatabaseException] with a descriptive [message],
  /// an optional underlying [cause], and an optional [stackTrace].
  const AppDatabaseException(
    this.message, {
    this.cause,
    this.stackTrace,
  });

  /// Human-readable description of the database failure.
  final String message;

  /// Underlying error object, if any (for example, `DatabaseException`).
  final Object? cause;

  /// Stack trace captured when the failure occurred, if available.
  final StackTrace? stackTrace;

  @override
  String toString() {
    if (cause == null) {
      return 'AppDatabaseException: $message';
    }
    return 'AppDatabaseException: $message (cause: $cause)';
  }
}
