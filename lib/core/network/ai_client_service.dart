import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/models.dart';
import '../storage/storage.dart';
import 'ai_client_exception.dart';
import 'ai_payload_mapper.dart';
import 'ai_stream_event.dart';
import 'sse_transformer.dart';

/// Unified, provider-agnostic interface for streaming completions, fetching
/// model catalogs, and verifying connectivity across all supported AI formats.
abstract interface class AiClientService {
  /// Streams a chat completion for [request] against [provider].
  ///
  /// Emits zero or more [AiStreamTokenEvent]s followed by a single terminal
  /// [AiStreamDoneEvent] or [AiStreamErrorEvent].
  ///
  /// Pass [cancelToken] to abort an in-flight stream immediately (e.g. when
  /// the user taps "Stop Generating"). Pass [apiKeyOverride] only for
  /// unsaved provider configurations.
  Stream<AiStreamEvent> streamChat({
    required AiProvider provider,
    required AiChatRequest request,
    CancelToken? cancelToken,
    String? apiKeyOverride,
  });

  /// Fetches the available model catalog for [provider].
  ///
  /// Throws [AiClientException] on authentication, network, or server errors.
  Future<List<AiModel>> fetchModels({
    required AiProvider provider,
    CancelToken? cancelToken,
    String? apiKeyOverride,
  });

  /// Verifies connectivity and authentication against [provider] and measures
  /// round-trip latency. Never throws uncaught exceptions.
  Future<ConnectionTestResult> testConnection({
    required AiProvider provider,
    CancelToken? cancelToken,
    String? apiKeyOverride,
  });
}

/// [Dio]-backed implementation of [AiClientService] supporting OpenAI Chat
/// Completions, OpenAI Responses, Google Gemini (`?alt=sse`), and Anthropic
/// Messages streaming.
class DioAiClientService implements AiClientService {
  const DioAiClientService({
    required Dio dio,
    required SecureKeyRepository secureKeyRepository,
  })  : _dio = dio,
        _secureKeyRepository = secureKeyRepository;

  final Dio _dio;
  final SecureKeyRepository _secureKeyRepository;

  @override
  Stream<AiStreamEvent> streamChat({
    required AiProvider provider,
    required AiChatRequest request,
    CancelToken? cancelToken,
    String? apiKeyOverride,
  }) async* {
    final String? apiKey;
    try {
      _validateBaseUrl(provider);
      apiKey = await _resolveApiKey(
        provider: provider,
        apiKeyOverride: apiKeyOverride,
      );
    } on AiClientException catch (error) {
      yield AiStreamErrorEvent(error: error);
      return;
    }

    final String endpoint = AiPayloadMapper.buildChatEndpoint(
      provider: provider,
      modelId: request.modelId,
    );
    final Map<String, String> headers = AiPayloadMapper.buildHeaders(
      format: provider.apiFormat,
      apiKey: apiKey,
      acceptEventStream: true,
    );
    final Map<String, dynamic> body = AiPayloadMapper.buildChatRequestBody(
      format: provider.apiFormat,
      request: request,
    );

    final StringBuffer fullTextBuffer = StringBuffer();
    String? finalTextFallback;
    String? finishReason;
    String? incompleteReason;
    bool hasReasoningActivity = false;
    AiTokenUsage? usage;
    int? anthropicInputTokens;
    int? anthropicOutputTokens;

    try {
      final Response<ResponseBody> response = await _dio.post<ResponseBody>(
        endpoint,
        data: body,
        cancelToken: cancelToken,
        options: Options(
          headers: headers,
          responseType: ResponseType.stream,
        ),
      );

      final ResponseBody? responseBody = response.data;
      if (responseBody == null) {
        yield const AiStreamErrorEvent(
          error: AiClientException(
            type: AiErrorType.invalidResponse,
            message: 'Provider returned an empty stream response.',
          ),
        );
        return;
      }

      await for (final SseEvent sseEvent
          in parseSseByteStream(responseBody.stream)) {
        if (cancelToken?.isCancelled ?? false) {
          yield const AiStreamErrorEvent(
            error: AiClientException(
              type: AiErrorType.cancelled,
              message: 'Generation stopped.',
            ),
          );
          return;
        }

        final ParsedSseChunk chunk = AiPayloadMapper.parseSseEvent(
          format: provider.apiFormat,
          event: sseEvent,
        );

        if (chunk.errorMessage != null) {
          yield AiStreamErrorEvent(
            error: AiClientException(
              type: AiErrorType.serverError,
              message: AiClientException.sanitizeMessage(chunk.errorMessage!),
              providerErrorCode: chunk.errorCode,
            ),
          );
          return;
        }

        if (chunk.textDelta != null && chunk.textDelta!.isNotEmpty) {
          fullTextBuffer.write(chunk.textDelta);
          yield AiStreamTokenEvent(text: chunk.textDelta!);
        }

        if (chunk.finalTextFallback != null &&
            chunk.finalTextFallback!.isNotEmpty) {
          finalTextFallback = chunk.finalTextFallback;
        }
        if (chunk.hasReasoningActivity) {
          hasReasoningActivity = true;
        }
        if (chunk.finishReason != null) {
          finishReason = chunk.finishReason;
        }
        if (chunk.incompleteReason != null) {
          incompleteReason = chunk.incompleteReason;
        }
        if (chunk.usage != null) {
          usage = chunk.usage;
        }
        if (chunk.partialInputTokens != null) {
          anthropicInputTokens = chunk.partialInputTokens;
        }
        if (chunk.partialOutputTokens != null) {
          anthropicOutputTokens = chunk.partialOutputTokens;
        }

        if (chunk.isDone) {
          break;
        }
      }

      if (fullTextBuffer.isEmpty &&
          finalTextFallback != null &&
          finalTextFallback.isNotEmpty) {
        fullTextBuffer.write(finalTextFallback);
        yield AiStreamTokenEvent(text: finalTextFallback);
      }

      if (usage == null &&
          (anthropicInputTokens != null || anthropicOutputTokens != null)) {
        final int prompt = anthropicInputTokens ?? 0;
        final int completion = anthropicOutputTokens ?? 0;
        usage = AiTokenUsage(
          promptTokens: prompt,
          completionTokens: completion,
          totalTokens: prompt + completion,
        );
      }

      final String fullText = fullTextBuffer.toString();
      if (fullText.trim().isEmpty) {
        final String? emptyOutputError = _buildEmptyOutputErrorMessage(
          finishReason: finishReason,
          incompleteReason: incompleteReason,
          hasReasoningActivity: hasReasoningActivity,
          usage: usage,
        );
        if (emptyOutputError != null) {
          yield AiStreamErrorEvent(
            error: AiClientException(
              type: AiErrorType.invalidResponse,
              message: emptyOutputError,
              providerErrorCode: incompleteReason ?? finishReason,
            ),
          );
          return;
        }
      }

      yield AiStreamDoneEvent(
        fullText: fullText,
        usage: usage,
        finishReason: finishReason,
      );
    } on DioException catch (error) {
      final ExtractedProviderError extracted = await _extractDioError(error);
      yield AiStreamErrorEvent(
        error: AiClientException.fromDioException(
          error,
          extractedMessage: extracted.message,
          providerErrorCode: extracted.code,
        ),
      );
    } on AiClientException catch (error) {
      yield AiStreamErrorEvent(error: error);
    } catch (error) {
      if (cancelToken?.isCancelled ?? false) {
        yield const AiStreamErrorEvent(
          error: AiClientException(
            type: AiErrorType.cancelled,
            message: 'Generation stopped.',
          ),
        );
        return;
      }
      yield AiStreamErrorEvent(
        error: AiClientException(
          type: AiErrorType.unknown,
          message: 'An unexpected error occurred while streaming the response.',
          cause: error.runtimeType,
        ),
      );
    }
  }

  @override
  Future<List<AiModel>> fetchModels({
    required AiProvider provider,
    CancelToken? cancelToken,
    String? apiKeyOverride,
  }) {
    return _fetchModelsInternal(
      provider: provider,
      cancelToken: cancelToken,
      apiKeyOverride: apiKeyOverride,
      allowAnthropicFallback: true,
    );
  }

  @override
  Future<ConnectionTestResult> testConnection({
    required AiProvider provider,
    CancelToken? cancelToken,
    String? apiKeyOverride,
  }) async {
    final Stopwatch stopwatch = Stopwatch()..start();

    try {
      final List<AiModel> models = await _fetchModelsInternal(
        provider: provider,
        cancelToken: cancelToken,
        apiKeyOverride: apiKeyOverride,
        allowAnthropicFallback: false,
      );
      stopwatch.stop();

      final String modelLabel =
          models.length == 1 ? '1 model' : '${models.length} models';
      return ConnectionTestResult(
        isSuccess: true,
        message: 'Connected successfully ($modelLabel available).',
        statusCode: 200,
        latency: stopwatch.elapsed,
        modelCount: models.length,
      );
    } on AiClientException catch (error) {
      stopwatch.stop();
      return ConnectionTestResult(
        isSuccess: false,
        message: error.message,
        statusCode: error.statusCode,
        latency: stopwatch.elapsed,
      );
    } catch (_) {
      stopwatch.stop();
      return ConnectionTestResult(
        isSuccess: false,
        message: 'Connection test failed unexpectedly.',
        latency: stopwatch.elapsed,
      );
    }
  }

  Future<List<AiModel>> _fetchModelsInternal({
    required AiProvider provider,
    required bool allowAnthropicFallback,
    CancelToken? cancelToken,
    String? apiKeyOverride,
  }) async {
    _validateBaseUrl(provider);

    final String? apiKey = await _resolveApiKey(
      provider: provider,
      apiKeyOverride: apiKeyOverride,
    );

    final String endpoint = AiPayloadMapper.buildModelsEndpoint(
      provider: provider,
    );
    final Map<String, String> headers = AiPayloadMapper.buildHeaders(
      format: provider.apiFormat,
      apiKey: apiKey,
    );

    try {
      final Response<Object?> response = await _dio.get<Object?>(
        endpoint,
        cancelToken: cancelToken,
        options: Options(
          headers: headers,
          responseType: ResponseType.json,
        ),
      );

      return AiPayloadMapper.parseModelsResponse(
        format: provider.apiFormat,
        providerId: provider.id,
        responseData: response.data,
      );
    } on DioException catch (error) {
      final int? statusCode = error.response?.statusCode;
      if (allowAnthropicFallback &&
          provider.apiFormat == ApiFormat.anthropic &&
          (statusCode == 404 || statusCode == 405)) {
        return AiPayloadMapper.fallbackAnthropicModels(provider.id);
      }

      final ExtractedProviderError extracted = await _extractDioError(error);
      throw AiClientException.fromDioException(
        error,
        extractedMessage: extracted.message,
        providerErrorCode: extracted.code,
      );
    } on AiClientException {
      rethrow;
    } catch (error) {
      throw AiClientException(
        type: AiErrorType.unknown,
        message: 'Failed to load models from ${provider.name}.',
        cause: error.runtimeType,
      );
    }
  }

  void _validateBaseUrl(AiProvider provider) {
    final Uri? uri = Uri.tryParse(
      AiPayloadMapper.normalizeBaseUrl(provider.baseUrl),
    );
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw AiClientException(
        type: AiErrorType.badRequest,
        message:
            'Invalid Base URL for ${provider.name}. Use a valid http:// or https:// URL.',
      );
    }
  }

  Future<String?> _resolveApiKey({
    required AiProvider provider,
    String? apiKeyOverride,
  }) async {
    String? resolved = apiKeyOverride?.trim();
    if (resolved == null || resolved.isEmpty) {
      final String keyRef = provider.apiKeyRef.trim();
      if (keyRef.isNotEmpty) {
        try {
          resolved = await _secureKeyRepository.readApiKey(keyRef);
        } on SecureStorageException catch (error) {
          throw AiClientException(
            type: AiErrorType.missingApiKey,
            message:
                'Unable to read API key for ${provider.name} from secure storage.',
            cause: error.runtimeType,
          );
        }
      }
    }

    final bool hasKey = resolved != null && resolved.isNotEmpty;
    final bool requiresKey = switch (provider.apiFormat) {
      ApiFormat.openaiCompatible || ApiFormat.openaiResponses => false,
      ApiFormat.gemini || ApiFormat.anthropic => true,
    };

    if (requiresKey && !hasKey) {
      throw AiClientException(
        type: AiErrorType.missingApiKey,
        message:
            'API key is missing for ${provider.name}. Please configure it in Provider Settings.',
      );
    }

    return hasKey ? resolved : null;
  }

  String? _buildEmptyOutputErrorMessage({
    required String? finishReason,
    required String? incompleteReason,
    required bool hasReasoningActivity,
    required AiTokenUsage? usage,
  }) {
    final String? normalizedIncomplete = incompleteReason?.trim().toLowerCase();
    final String? normalizedFinish = finishReason?.trim().toLowerCase();

    if (normalizedIncomplete == 'max_output_tokens' ||
        normalizedFinish == 'length' ||
        normalizedFinish == 'max_tokens' ||
        normalizedFinish == 'max_output_tokens') {
      return 'The reasoning model stopped with status "incomplete" '
          '(max_output_tokens) before producing visible text. Try increasing '
          'max output tokens, using a shorter prompt, or switching models.';
    }

    if (normalizedIncomplete == 'content_filter' ||
        normalizedFinish == 'content_filter' ||
        normalizedFinish == 'safety') {
      return 'The model stopped with status "incomplete" (content_filter) '
          'before returning any text.';
    }

    if (normalizedFinish == 'incomplete' || normalizedIncomplete != null) {
      final String? rawReason = incompleteReason?.trim();
      final String reasonSuffix = (rawReason != null &&
              rawReason.isNotEmpty &&
              normalizedIncomplete != 'incomplete')
          ? ' ($rawReason)'
          : '';
      return 'The model returned an incomplete response with no visible '
          'text$reasonSuffix. Reasoning models may exhaust their output '
          'budget before answering — try again or switch models.';
    }

    if (hasReasoningActivity || (usage != null && usage.completionTokens > 0)) {
      return 'The reasoning model finished without producing visible text. '
          'Try increasing max output tokens, using a shorter prompt, or '
          'switching models.';
    }

    return null;
  }

  Future<ExtractedProviderError> _extractDioError(DioException error) async {
    final Object? responseData = error.response?.data;
    if (responseData == null) {
      return ExtractedProviderError.empty;
    }

    if (responseData is ResponseBody) {
      try {
        final String rawBody = await readResponseBodyAsString(responseData);
        return AiPayloadMapper.extractErrorFromBody(rawBody);
      } catch (_) {
        return ExtractedProviderError.empty;
      }
    }

    return AiPayloadMapper.extractErrorFromBody(responseData);
  }
}

/// Configured [Dio] instance for AI provider communication.
///
/// Security: intentionally does not attach HTTP header/body logging
/// interceptors so API keys are never written to console logs.
final Provider<Dio> dioProvider = Provider<Dio>(
  (ref) => Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 30),
      sendTimeout: const Duration(seconds: 60),
      receiveTimeout: const Duration(seconds: 120),
    ),
  ),
);

/// Riverpod provider exposing the unified [AiClientService].
final Provider<AiClientService> aiClientServiceProvider =
    Provider<AiClientService>(
  (ref) => DioAiClientService(
    dio: ref.watch(dioProvider),
    secureKeyRepository: ref.watch(secureKeyRepositoryProvider),
  ),
);
