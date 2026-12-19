import '../database/database_schema.dart';

/// Supported AI provider wire formats.
enum ApiFormat {
  openaiCompatible,
  gemini,
  anthropic;

  /// SQLite `providers.api_format` column value.
  String get dbValue => switch (this) {
        ApiFormat.openaiCompatible => DbApiFormatValues.openaiCompatible,
        ApiFormat.gemini => DbApiFormatValues.gemini,
        ApiFormat.anthropic => DbApiFormatValues.anthropic,
      };

  /// Human-readable label shown in provider configuration screens.
  String get displayName => switch (this) {
        ApiFormat.openaiCompatible => 'OpenAI-Compatible',
        ApiFormat.gemini => 'Google Gemini',
        ApiFormat.anthropic => 'Anthropic',
      };

  /// Default API base URL suggested when configuring a provider.
  String get defaultBaseUrl => switch (this) {
        ApiFormat.openaiCompatible => 'https://api.openai.com/v1',
        ApiFormat.gemini => 'https://generativelanguage.googleapis.com/v1beta',
        ApiFormat.anthropic => 'https://api.anthropic.com/v1',
      };

  /// Parses [value] into an [ApiFormat], or returns `null` if unrecognized.
  static ApiFormat? tryParse(String value) {
    switch (value.trim().toLowerCase()) {
      case DbApiFormatValues.openaiCompatible:
      case 'openai':
      case 'openai-compatible':
        return ApiFormat.openaiCompatible;
      case DbApiFormatValues.gemini:
        return ApiFormat.gemini;
      case DbApiFormatValues.anthropic:
        return ApiFormat.anthropic;
      default:
        return null;
    }
  }

  /// Parses a persisted database [value] into an [ApiFormat].
  ///
  /// Throws an [ArgumentError] if [value] does not match a known format.
  static ApiFormat fromDbValue(String value) {
    final ApiFormat? parsed = tryParse(value);
    if (parsed == null) {
      throw ArgumentError.value(
        value,
        'value',
        'Unsupported ApiFormat value',
      );
    }
    return parsed;
  }
}
