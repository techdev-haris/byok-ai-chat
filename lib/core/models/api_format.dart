import '../database/database_schema.dart';

/// Supported AI provider wire formats.
enum ApiFormat {
  openaiCompatible,
  openaiResponses,
  anthropic,
  gemini;

  /// SQLite `providers.api_format` column value.
  String get dbValue => switch (this) {
        ApiFormat.openaiCompatible => DbApiFormatValues.openaiCompatible,
        ApiFormat.openaiResponses => DbApiFormatValues.openaiResponses,
        ApiFormat.anthropic => DbApiFormatValues.anthropic,
        ApiFormat.gemini => DbApiFormatValues.gemini,
      };

  /// Human-readable label shown in provider configuration screens.
  String get displayName => switch (this) {
        ApiFormat.openaiCompatible => 'OpenAI Chat Completions',
        ApiFormat.openaiResponses => 'OpenAI Responses',
        ApiFormat.anthropic => 'Anthropic Messages',
        ApiFormat.gemini => 'Google Gemini',
      };

  /// Default API base URL suggested when configuring a provider.
  String get defaultBaseUrl => switch (this) {
        ApiFormat.openaiCompatible => 'https://api.openai.com/v1',
        ApiFormat.openaiResponses => 'https://api.openai.com/v1',
        ApiFormat.anthropic => 'https://api.anthropic.com/v1',
        ApiFormat.gemini => 'https://generativelanguage.googleapis.com/v1beta',
      };

  /// Parses [value] into an [ApiFormat], or returns `null` if unrecognized.
  static ApiFormat? tryParse(String value) {
    switch (value.trim().toLowerCase()) {
      case DbApiFormatValues.openaiCompatible:
      case 'openai':
      case 'openai-compatible':
      case 'chat_completions':
      case 'openai_chat_completions':
        return ApiFormat.openaiCompatible;
      case DbApiFormatValues.openaiResponses:
      case 'responses':
      case 'openai-responses':
        return ApiFormat.openaiResponses;
      case DbApiFormatValues.gemini:
        return ApiFormat.gemini;
      case DbApiFormatValues.anthropic:
      case 'anthropic_messages':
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
