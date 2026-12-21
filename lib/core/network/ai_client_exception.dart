import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

/// Categorized error kinds produced by `AiClientService`.
enum AiErrorType {
  unauthorized,
  forbidden,
  rateLimited,
  badRequest,
  notFound,
  serverError,
  networkTimeout,
  connectionError,
  cancelled,
  invalidResponse,
  missingApiKey,
  unknown,
}

/// Typed, user-safe exception raised by AI provider networking operations.
///
/// Security: raw API keys and authorization headers are never embedded in
/// [message] or [toString].
@immutable
class AiClientException implements Exception {
  const AiClientException({
    required this.type,
    required this.message,
    this.statusCode,
    this.providerErrorCode,
    this.cause,
  });

  /// Maps a [DioException] into a categorized [AiClientException] with a
  /// sanitized, user-friendly message.
  factory AiClientException.fromDioException(
    DioException error, {
    String? extractedMessage,
    String? providerErrorCode,
  }) {
    final String? sanitizedDetail =
        extractedMessage == null ? null : _sanitizeOrNull(extractedMessage);

    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return AiClientException(
          type: AiErrorType.networkTimeout,
          message: 'Request timed out. Check your connection or try again.',
          providerErrorCode: providerErrorCode,
          cause: error.type,
        );
      case DioExceptionType.connectionError:
        return AiClientException(
          type: AiErrorType.connectionError,
          message:
              'Unable to reach the provider. Check your Base URL and internet connection.',
          providerErrorCode: providerErrorCode,
          cause: error.type,
        );
      case DioExceptionType.badCertificate:
        return AiClientException(
          type: AiErrorType.connectionError,
          message: 'SSL certificate verification failed. Check your Base URL.',
          providerErrorCode: providerErrorCode,
          cause: error.type,
        );
      case DioExceptionType.cancel:
        return AiClientException(
          type: AiErrorType.cancelled,
          message: 'Generation stopped.',
          providerErrorCode: providerErrorCode,
          cause: error.type,
        );
      case DioExceptionType.badResponse:
        final int? statusCode = error.response?.statusCode;
        return _fromHttpStatus(
          statusCode: statusCode,
          sanitizedDetail: sanitizedDetail,
          providerErrorCode: providerErrorCode,
        );
      default:
        if (error.type.name.toLowerCase().contains('timeout')) {
          return AiClientException(
            type: AiErrorType.networkTimeout,
            message: 'Request timed out. Check your connection or try again.',
            providerErrorCode: providerErrorCode,
            cause: error.type,
          );
        }
        final String fallbackMessage = sanitizedDetail ??
            'Unable to complete the request. Check your connection and try again.';
        return AiClientException(
          type: AiErrorType.unknown,
          message: fallbackMessage,
          statusCode: error.response?.statusCode,
          providerErrorCode: providerErrorCode,
          cause: error.type,
        );
    }
  }

  final AiErrorType type;
  final String message;
  final int? statusCode;
  final String? providerErrorCode;
  final Object? cause;

  /// Whether retrying the same request later has a reasonable chance of success.
  bool get isRetryable =>
      type == AiErrorType.rateLimited ||
      type == AiErrorType.serverError ||
      type == AiErrorType.networkTimeout ||
      type == AiErrorType.connectionError;

  /// Whether the request was intentionally cancelled by the caller.
  bool get isCancelled => type == AiErrorType.cancelled;

  static final RegExp _bearerTokenPattern = RegExp(
    r'Bearer\s+[A-Za-z0-9._\-+/=]+',
    caseSensitive: false,
  );
  static final RegExp _openAiKeyPattern = RegExp(
    r'\bsk-(?:proj-|ant-|or-v1-)?[A-Za-z0-9_\-]{10,}\b',
  );
  static final RegExp _googleKeyPattern = RegExp(
    r'\bAIza[A-Za-z0-9_\-]{20,}\b',
  );
  static final RegExp _headerOrParamSecretPattern = RegExp(
    r'''(api[_-]?key|x-api-key|x-goog-api-key|authorization)\s*[:=]\s*[^\s,"'&}\]]+''',
    caseSensitive: false,
  );
  static final RegExp _queryKeyPattern = RegExp(
    r'([?&]key=)[A-Za-z0-9_\-]{8,}',
    caseSensitive: false,
  );

  /// Strips accidentally echoed credentials and truncates overly verbose
  /// provider error payloads before displaying them in the UI.
  static String sanitizeMessage(String raw) {
    String sanitized = raw
        .replaceAll(_bearerTokenPattern, 'Bearer [REDACTED]')
        .replaceAll(_openAiKeyPattern, '[REDACTED]')
        .replaceAll(_googleKeyPattern, '[REDACTED]')
        .replaceAllMapped(
          _headerOrParamSecretPattern,
          (Match match) => '${match.group(1)}=[REDACTED]',
        )
        .replaceAllMapped(
          _queryKeyPattern,
          (Match match) => '${match.group(1)}[REDACTED]',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    if (sanitized.length > 300) {
      sanitized = '${sanitized.substring(0, 297)}...';
    }
    return sanitized;
  }

  static String? _sanitizeOrNull(String raw) {
    final String cleaned = sanitizeMessage(raw);
    return cleaned.isEmpty ? null : cleaned;
  }

  static AiClientException _fromHttpStatus({
    required int? statusCode,
    required String? sanitizedDetail,
    required String? providerErrorCode,
  }) {
    if (statusCode == 401) {
      final String message = sanitizedDetail != null
          ? 'Authentication failed (401): $sanitizedDetail'
          : 'Authentication failed (401). Please verify your API key.';
      return AiClientException(
        type: AiErrorType.unauthorized,
        message: message,
        statusCode: statusCode,
        providerErrorCode: providerErrorCode,
      );
    }
    if (statusCode == 403) {
      final String message = sanitizedDetail != null
          ? 'Access denied (403): $sanitizedDetail'
          : 'Access denied (403). Your API key may lack permission for this model.';
      return AiClientException(
        type: AiErrorType.forbidden,
        message: message,
        statusCode: statusCode,
        providerErrorCode: providerErrorCode,
      );
    }
    if (statusCode == 404) {
      final String message = sanitizedDetail != null
          ? 'Endpoint or model not found (404): $sanitizedDetail'
          : 'Endpoint or model not found (404). Verify Base URL and model ID.';
      return AiClientException(
        type: AiErrorType.notFound,
        message: message,
        statusCode: statusCode,
        providerErrorCode: providerErrorCode,
      );
    }
    if (statusCode == 429) {
      final String message = sanitizedDetail != null
          ? 'Rate limit or quota exceeded (429): $sanitizedDetail'
          : 'Rate limit or quota exceeded (429). Please wait and try again.';
      return AiClientException(
        type: AiErrorType.rateLimited,
        message: message,
        statusCode: statusCode,
        providerErrorCode: providerErrorCode,
      );
    }
    if (statusCode == 400 || statusCode == 422) {
      final String message = sanitizedDetail != null
          ? 'Invalid request ($statusCode): $sanitizedDetail'
          : 'Invalid request ($statusCode). Check your model ID and message input.';
      return AiClientException(
        type: AiErrorType.badRequest,
        message: message,
        statusCode: statusCode,
        providerErrorCode: providerErrorCode,
      );
    }
    if (statusCode != null && statusCode >= 500 && statusCode <= 599) {
      final String message = sanitizedDetail != null
          ? 'Provider server error ($statusCode): $sanitizedDetail'
          : 'Provider server error ($statusCode). Please try again later.';
      return AiClientException(
        type: AiErrorType.serverError,
        message: message,
        statusCode: statusCode,
        providerErrorCode: providerErrorCode,
      );
    }

    final String message = sanitizedDetail ??
        'Provider returned an unexpected error (${statusCode ?? 'unknown'}).';
    return AiClientException(
      type: AiErrorType.unknown,
      message: message,
      statusCode: statusCode,
      providerErrorCode: providerErrorCode,
    );
  }

  @override
  String toString() {
    return 'AiClientException('
        'type: ${type.name}, '
        'statusCode: $statusCode, '
        'providerErrorCode: $providerErrorCode, '
        'message: $message'
        ')';
  }
}
