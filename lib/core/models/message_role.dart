import '../database/database_schema.dart';

/// Role of a message within a chat conversation.
enum MessageRole {
  user,
  assistant,
  system;

  /// SQLite `messages.role` column value.
  String get dbValue => switch (this) {
        MessageRole.user => DbMessageRoleValues.user,
        MessageRole.assistant => DbMessageRoleValues.assistant,
        MessageRole.system => DbMessageRoleValues.system,
      };

  /// Parses [value] into a [MessageRole], or returns `null` if unrecognized.
  static MessageRole? tryParse(String value) {
    switch (value.trim().toLowerCase()) {
      case DbMessageRoleValues.user:
        return MessageRole.user;
      case DbMessageRoleValues.assistant:
        return MessageRole.assistant;
      case DbMessageRoleValues.system:
        return MessageRole.system;
      default:
        return null;
    }
  }

  /// Parses a persisted database [value] into a [MessageRole].
  ///
  /// Throws an [ArgumentError] if [value] does not match a known role.
  static MessageRole fromDbValue(String value) {
    final MessageRole? parsed = tryParse(value);
    if (parsed == null) {
      throw ArgumentError.value(
        value,
        'value',
        'Unsupported MessageRole value',
      );
    }
    return parsed;
  }
}
