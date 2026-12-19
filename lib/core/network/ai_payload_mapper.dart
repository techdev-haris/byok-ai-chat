import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models/models.dart';
import 'sse_transformer.dart';

/// Normalized result of parsing a single SSE event from any supported provider.
@immutable
class ParsedSseChunk {
  const ParsedSseChunk({
    this.textDelta,
    this.isDone = false,
    this.finishReason,
    this.usage,
    this.partialInputTokens,
    this.partialOutputTokens,
    this.errorMessage,
    this.errorCode,
  });

  static const ParsedSseChunk empty = ParsedSseChunk();

  final String? textDelta;
  final bool isDone;
  final String? finishReason;
  final AiTokenUsage? usage;
  final int? partialInputTokens;
  final int? partialOutputTokens;
  final String? errorMessage;
  final String? errorCode;
}

/// Extracted provider-specific error details from an HTTP error response body.
@immutable
class ExtractedProviderError {
  const ExtractedProviderError({
    this.message,
    this.code,
  });

  static const ExtractedProviderError empty = ExtractedProviderError();

  final String? message;
  final String? code;
}

/// Pure, provider-agnostic mapper for normalizing endpoints, headers,
/// multimodal JSON payloads, model catalogs, and SSE chunks across
/// [ApiFormat.openaiCompatible], [ApiFormat.gemini], and [ApiFormat.anthropic].
class AiPayloadMapper {
  const AiPayloadMapper._();

  static const String anthropicVersion = '2023-06-01';
  static const int defaultAnthropicMaxTokens = 4096;

  /// Trims whitespace and strips trailing slashes from [baseUrl].
  static String normalizeBaseUrl(String baseUrl) {
    String normalized = baseUrl.trim();
    while (normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  /// Strips a leading `models/` prefix from Gemini model identifiers.
  static String normalizeGeminiModelId(String modelId) {
    final String trimmed = modelId.trim();
    if (trimmed.startsWith('models/')) {
      return trimmed.substring('models/'.length);
    }
    return trimmed;
  }

  /// Resolves the streaming chat completion URL for [provider] and [modelId].
  static String buildChatEndpoint({
    required AiProvider provider,
    required String modelId,
  }) {
    final String base = normalizeBaseUrl(provider.baseUrl);
    switch (provider.apiFormat) {
      case ApiFormat.openaiCompatible:
        if (base.endsWith('/chat/completions')) {
          return base;
        }
        return '$base/chat/completions';
      case ApiFormat.gemini:
        final String cleanModel = normalizeGeminiModelId(modelId);
        return '$base/models/${Uri.encodeComponent(cleanModel)}'
            ':streamGenerateContent?alt=sse';
      case ApiFormat.anthropic:
        if (base.endsWith('/messages')) {
          return base;
        }
        return '$base/messages';
    }
  }

  /// Resolves the model catalog URL for [provider].
  static String buildModelsEndpoint({
    required AiProvider provider,
  }) {
    final String base = normalizeBaseUrl(provider.baseUrl);
    switch (provider.apiFormat) {
      case ApiFormat.openaiCompatible:
        if (base.endsWith('/models')) {
          return base;
        }
        if (base.endsWith('/chat/completions')) {
          final String root = base.substring(
            0,
            base.length - '/chat/completions'.length,
          );
          return '$root/models';
        }
        return '$base/models';
      case ApiFormat.gemini:
        if (base.endsWith('/models')) {
          return base;
        }
        return '$base/models';
      case ApiFormat.anthropic:
        if (base.endsWith('/models')) {
          return base;
        }
        if (base.endsWith('/messages')) {
          final String root = base.substring(
            0,
            base.length - '/messages'.length,
          );
          return '$root/models';
        }
        return '$base/models';
    }
  }

  /// Builds HTTP headers for [format], placing API keys strictly in headers
  /// (never in URL query parameters).
  static Map<String, String> buildHeaders({
    required ApiFormat format,
    required String? apiKey,
    bool acceptEventStream = false,
  }) {
    final Map<String, String> headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': acceptEventStream ? 'text/event-stream' : 'application/json',
    };

    final String? normalizedKey =
        (apiKey != null && apiKey.trim().isNotEmpty) ? apiKey.trim() : null;

    switch (format) {
      case ApiFormat.openaiCompatible:
        if (normalizedKey != null) {
          headers['Authorization'] = 'Bearer $normalizedKey';
        }
      case ApiFormat.gemini:
        if (normalizedKey != null) {
          headers['x-goog-api-key'] = normalizedKey;
        }
      case ApiFormat.anthropic:
        headers['anthropic-version'] = anthropicVersion;
        if (normalizedKey != null) {
          headers['x-api-key'] = normalizedKey;
        }
    }

    return headers;
  }

  /// Builds the provider-specific streaming chat request JSON body.
  static Map<String, dynamic> buildChatRequestBody({
    required ApiFormat format,
    required AiChatRequest request,
  }) {
    switch (format) {
      case ApiFormat.openaiCompatible:
        return _buildOpenAiRequestBody(request);
      case ApiFormat.gemini:
        return _buildGeminiRequestBody(request);
      case ApiFormat.anthropic:
        return _buildAnthropicRequestBody(request);
    }
  }

  /// Parses a single [SseEvent] according to [format].
  static ParsedSseChunk parseSseEvent({
    required ApiFormat format,
    required SseEvent event,
  }) {
    final String trimmedData = event.data.trim();
    if (trimmedData.isEmpty) {
      return ParsedSseChunk.empty;
    }

    switch (format) {
      case ApiFormat.openaiCompatible:
        return _parseOpenAiSseData(trimmedData);
      case ApiFormat.gemini:
        return _parseGeminiSseData(trimmedData);
      case ApiFormat.anthropic:
        return _parseAnthropicSseEvent(event.event, trimmedData);
    }
  }

  /// Parses a provider's model listing response into sorted [AiModel] entries.
  static List<AiModel> parseModelsResponse({
    required ApiFormat format,
    required String providerId,
    required Object? responseData,
    DateTime? now,
  }) {
    final DateTime timestamp = now ?? DateTime.now();
    final Object? decoded = _decodeIfString(responseData);

    final List<AiModel> parsed = switch (format) {
      ApiFormat.openaiCompatible => _parseOpenAiModels(
          providerId: providerId,
          decoded: decoded,
          timestamp: timestamp,
        ),
      ApiFormat.gemini => _parseGeminiModels(
          providerId: providerId,
          decoded: decoded,
          timestamp: timestamp,
        ),
      ApiFormat.anthropic => _parseAnthropicModels(
          providerId: providerId,
          decoded: decoded,
          timestamp: timestamp,
        ),
    };

    final Map<String, AiModel> uniqueByModelId = <String, AiModel>{};
    for (final AiModel model in parsed) {
      uniqueByModelId.putIfAbsent(model.modelId, () => model);
    }

    final List<AiModel> sorted = uniqueByModelId.values.toList()
      ..sort(
        (AiModel a, AiModel b) =>
            a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
      );
    return sorted;
  }

  /// Fallback Claude model list used only when a custom Anthropic-compatible
  /// proxy does not implement `GET /v1/models` (HTTP 404/405).
  static List<AiModel> fallbackAnthropicModels(
    String providerId, {
    DateTime? now,
  }) {
    final DateTime timestamp = now ?? DateTime.now();
    const List<({String id, String name, int contextWindow})> defaults =
        <({String id, String name, int contextWindow})>[
      (
        id: 'claude-sonnet-4-20250514',
        name: 'Claude Sonnet 4',
        contextWindow: 200000,
      ),
      (
        id: 'claude-3-7-sonnet-20250219',
        name: 'Claude 3.7 Sonnet',
        contextWindow: 200000,
      ),
      (
        id: 'claude-3-5-sonnet-20241022',
        name: 'Claude 3.5 Sonnet',
        contextWindow: 200000,
      ),
      (
        id: 'claude-3-5-haiku-20241022',
        name: 'Claude 3.5 Haiku',
        contextWindow: 200000,
      ),
      (
        id: 'claude-3-opus-20240229',
        name: 'Claude 3 Opus',
        contextWindow: 200000,
      ),
    ];

    return defaults
        .map(
          (({String id, String name, int contextWindow}) entry) => AiModel(
            id: '${providerId}_${entry.id}',
            providerId: providerId,
            modelId: entry.id,
            displayName: entry.name,
            supportsVision: true,
            contextWindow: entry.contextWindow,
            createdAt: timestamp,
          ),
        )
        .toList(growable: false);
  }

  /// Extracts a provider error message and code from a JSON or plain-text body.
  static ExtractedProviderError extractErrorFromBody(Object? body) {
    if (body == null) {
      return ExtractedProviderError.empty;
    }

    final Object? decoded = _decodeIfString(body);
    if (decoded is Map<String, dynamic>) {
      return _extractErrorFromMap(decoded);
    }
    if (decoded is List<dynamic> && decoded.isNotEmpty) {
      final Object? first = decoded.first;
      if (first is Map<String, dynamic>) {
        return _extractErrorFromMap(first);
      }
    }
    if (body is String) {
      final String trimmed = body.trim();
      if (trimmed.isNotEmpty) {
        return ExtractedProviderError(message: trimmed);
      }
    }
    return ExtractedProviderError.empty;
  }

  static Map<String, dynamic> _buildOpenAiRequestBody(AiChatRequest request) {
    final List<Map<String, dynamic>> messages = <Map<String, dynamic>>[];

    final String? systemPrompt = request.systemPrompt?.trim();
    if (systemPrompt != null && systemPrompt.isNotEmpty) {
      messages.add(<String, dynamic>{
        'role': 'system',
        'content': systemPrompt,
      });
    }

    for (final AiChatMessageInput msg in request.messages) {
      if (msg.images.isEmpty) {
        messages.add(<String, dynamic>{
          'role': msg.role.dbValue,
          'content': msg.text,
        });
      } else {
        final List<Map<String, dynamic>> contentParts = <Map<String, dynamic>>[];
        if (msg.text.isNotEmpty) {
          contentParts.add(<String, dynamic>{
            'type': 'text',
            'text': msg.text,
          });
        }
        for (final AiImageAttachment image in msg.images) {
          contentParts.add(<String, dynamic>{
            'type': 'image_url',
            'image_url': <String, dynamic>{
              'url': image.dataUri,
              'detail': image.detail ?? 'auto',
            },
          });
        }
        messages.add(<String, dynamic>{
          'role': msg.role.dbValue,
          'content': contentParts,
        });
      }
    }

    final Map<String, dynamic> body = <String, dynamic>{
      'model': request.modelId,
      'messages': messages,
      'temperature': request.temperature,
      'stream': true,
    };

    if (request.maxTokens != null) {
      body['max_tokens'] = request.maxTokens;
    }
    if (request.topP != null) {
      body['top_p'] = request.topP;
    }
    final List<String>? stopSequences = request.stopSequences;
    if (stopSequences != null && stopSequences.isNotEmpty) {
      body['stop'] = stopSequences;
    }

    return body;
  }

  static Map<String, dynamic> _buildGeminiRequestBody(AiChatRequest request) {
    final String? combinedSystem = _collectSystemPrompt(request);
    final List<Map<String, dynamic>> contents = <Map<String, dynamic>>[];

    for (final AiChatMessageInput msg in request.messages) {
      if (msg.role == MessageRole.system) {
        continue;
      }

      final String geminiRole =
          msg.role == MessageRole.assistant ? 'model' : 'user';
      final List<Map<String, dynamic>> parts = <Map<String, dynamic>>[];

      if (msg.text.isNotEmpty) {
        parts.add(<String, dynamic>{'text': msg.text});
      }
      for (final AiImageAttachment image in msg.images) {
        parts.add(<String, dynamic>{
          'inlineData': <String, dynamic>{
            'mimeType': image.mimeType,
            'data': image.base64Data,
          },
        });
      }
      if (parts.isEmpty) {
        if (contents.isNotEmpty && contents.last['role'] == geminiRole) {
          continue;
        }
        parts.add(<String, dynamic>{'text': ''});
      }

      if (contents.isNotEmpty && contents.last['role'] == geminiRole) {
        final List<Map<String, dynamic>> existingParts =
            contents.last['parts'] as List<Map<String, dynamic>>;
        existingParts.addAll(parts);
      } else {
        contents.add(<String, dynamic>{
          'role': geminiRole,
          'parts': parts,
        });
      }
    }

    final Map<String, dynamic> generationConfig = <String, dynamic>{
      'temperature': request.temperature,
    };
    if (request.maxTokens != null) {
      generationConfig['maxOutputTokens'] = request.maxTokens;
    }
    if (request.topP != null) {
      generationConfig['topP'] = request.topP;
    }
    final List<String>? stopSequences = request.stopSequences;
    if (stopSequences != null && stopSequences.isNotEmpty) {
      generationConfig['stopSequences'] = stopSequences;
    }

    final Map<String, dynamic> body = <String, dynamic>{
      'contents': contents,
      'generationConfig': generationConfig,
    };

    if (combinedSystem != null) {
      body['systemInstruction'] = <String, dynamic>{
        'parts': <Map<String, dynamic>>[
          <String, dynamic>{'text': combinedSystem},
        ],
      };
    }

    return body;
  }

  static Map<String, dynamic> _buildAnthropicRequestBody(
    AiChatRequest request,
  ) {
    final String? combinedSystem = _collectSystemPrompt(request);
    final List<Map<String, dynamic>> messages = <Map<String, dynamic>>[];

    for (final AiChatMessageInput msg in request.messages) {
      if (msg.role == MessageRole.system) {
        continue;
      }

      final bool hasNonEmptyText = msg.text.trim().isNotEmpty;
      if (!hasNonEmptyText && msg.images.isEmpty) {
        continue;
      }

      final String anthropicRole =
          msg.role == MessageRole.assistant ? 'assistant' : 'user';
      final bool shouldMergeWithPrevious =
          messages.isNotEmpty && messages.last['role'] == anthropicRole;

      if (shouldMergeWithPrevious) {
        final List<Map<String, dynamic>> existingBlocks;
        final Object? existingContent = messages.last['content'];
        if (existingContent is List<Map<String, dynamic>>) {
          existingBlocks = existingContent;
        } else if (existingContent is String) {
          existingBlocks = <Map<String, dynamic>>[
            if (existingContent.trim().isNotEmpty)
              <String, dynamic>{
                'type': 'text',
                'text': existingContent,
              },
          ];
          messages.last['content'] = existingBlocks;
        } else {
          existingBlocks = <Map<String, dynamic>>[];
          messages.last['content'] = existingBlocks;
        }

        for (final AiImageAttachment image in msg.images) {
          existingBlocks.add(<String, dynamic>{
            'type': 'image',
            'source': <String, dynamic>{
              'type': 'base64',
              'media_type': image.mimeType,
              'data': image.base64Data,
            },
          });
        }
        if (hasNonEmptyText) {
          existingBlocks.add(<String, dynamic>{
            'type': 'text',
            'text': msg.text,
          });
        }
      } else if (msg.images.isEmpty) {
        messages.add(<String, dynamic>{
          'role': anthropicRole,
          'content': msg.text,
        });
      } else {
        final List<Map<String, dynamic>> contentBlocks =
            <Map<String, dynamic>>[];
        for (final AiImageAttachment image in msg.images) {
          contentBlocks.add(<String, dynamic>{
            'type': 'image',
            'source': <String, dynamic>{
              'type': 'base64',
              'media_type': image.mimeType,
              'data': image.base64Data,
            },
          });
        }
        if (hasNonEmptyText) {
          contentBlocks.add(<String, dynamic>{
            'type': 'text',
            'text': msg.text,
          });
        }
        messages.add(<String, dynamic>{
          'role': anthropicRole,
          'content': contentBlocks,
        });
      }
    }

    final Map<String, dynamic> body = <String, dynamic>{
      'model': request.modelId,
      'max_tokens': request.maxTokens ?? defaultAnthropicMaxTokens,
      'temperature': request.temperature,
      'stream': true,
      'messages': messages,
    };

    if (combinedSystem != null) {
      body['system'] = combinedSystem;
    }
    if (request.topP != null) {
      body['top_p'] = request.topP;
    }
    final List<String>? stopSequences = request.stopSequences;
    if (stopSequences != null && stopSequences.isNotEmpty) {
      body['stop_sequences'] = stopSequences;
    }

    return body;
  }

  static String? _collectSystemPrompt(AiChatRequest request) {
    final List<String> segments = <String>[];
    final String? topLevel = request.systemPrompt?.trim();
    if (topLevel != null && topLevel.isNotEmpty) {
      segments.add(topLevel);
    }

    for (final AiChatMessageInput msg in request.messages) {
      if (msg.role == MessageRole.system) {
        final String text = msg.text.trim();
        if (text.isNotEmpty) {
          segments.add(text);
        }
      }
    }

    if (segments.isEmpty) {
      return null;
    }
    return segments.join('\n\n');
  }

  static ParsedSseChunk _parseOpenAiSseData(String data) {
    if (data == '[DONE]') {
      return const ParsedSseChunk(isDone: true);
    }

    final Map<String, dynamic>? json = _tryDecodeMap(data);
    if (json == null) {
      return ParsedSseChunk.empty;
    }

    if (json.containsKey('error')) {
      final ExtractedProviderError error = _extractErrorFromMap(json);
      return ParsedSseChunk(
        errorMessage: error.message ?? 'Provider stream error.',
        errorCode: error.code,
      );
    }

    String? textDelta;
    String? finishReason;

    final Object? choicesRaw = json['choices'];
    if (choicesRaw is List<dynamic> && choicesRaw.isNotEmpty) {
      final Object? firstChoice = choicesRaw.first;
      if (firstChoice is Map<String, dynamic>) {
        final Object? deltaRaw = firstChoice['delta'];
        if (deltaRaw is Map<String, dynamic>) {
          final Object? contentRaw = deltaRaw['content'];
          if (contentRaw is String && contentRaw.isNotEmpty) {
            textDelta = contentRaw;
          }
        }
        final Object? finishRaw = firstChoice['finish_reason'];
        if (finishRaw is String && finishRaw.isNotEmpty) {
          finishReason = finishRaw;
        }
      }
    }

    AiTokenUsage? usage;
    final Object? usageRaw = json['usage'];
    if (usageRaw is Map<String, dynamic>) {
      final int? prompt = _asInt(usageRaw['prompt_tokens']);
      final int? completion = _asInt(usageRaw['completion_tokens']);
      final int? total = _asInt(usageRaw['total_tokens']);
      if (prompt != null || completion != null || total != null) {
        final int p = prompt ?? 0;
        final int c = completion ?? 0;
        usage = AiTokenUsage(
          promptTokens: p,
          completionTokens: c,
          totalTokens: total ?? (p + c),
        );
      }
    }

    return ParsedSseChunk(
      textDelta: textDelta,
      finishReason: finishReason,
      usage: usage,
    );
  }

  static ParsedSseChunk _parseGeminiSseData(String data) {
    if (data == '[DONE]') {
      return const ParsedSseChunk(isDone: true);
    }

    final Map<String, dynamic>? json = _tryDecodeMap(data);
    if (json == null) {
      return ParsedSseChunk.empty;
    }

    if (json.containsKey('error')) {
      final ExtractedProviderError error = _extractErrorFromMap(json);
      return ParsedSseChunk(
        errorMessage: error.message ?? 'Gemini stream error.',
        errorCode: error.code,
      );
    }

    String? textDelta;
    String? finishReason;

    final Object? candidatesRaw = json['candidates'];
    if (candidatesRaw is List<dynamic> && candidatesRaw.isNotEmpty) {
      final Object? firstCandidate = candidatesRaw.first;
      if (firstCandidate is Map<String, dynamic>) {
        final Object? contentRaw = firstCandidate['content'];
        if (contentRaw is Map<String, dynamic>) {
          final Object? partsRaw = contentRaw['parts'];
          if (partsRaw is List<dynamic> && partsRaw.isNotEmpty) {
            final StringBuffer buffer = StringBuffer();
            for (final Object? part in partsRaw) {
              if (part is Map<String, dynamic>) {
                final Object? text = part['text'];
                if (text is String && text.isNotEmpty) {
                  buffer.write(text);
                }
              }
            }
            if (buffer.isNotEmpty) {
              textDelta = buffer.toString();
            }
          }
        }
        final Object? finishRaw = firstCandidate['finishReason'];
        if (finishRaw is String && finishRaw.isNotEmpty) {
          finishReason = finishRaw;
        }
      }
    }

    AiTokenUsage? usage;
    final Object? usageRaw = json['usageMetadata'];
    if (usageRaw is Map<String, dynamic>) {
      final int? prompt = _asInt(usageRaw['promptTokenCount']);
      final int? candidates = _asInt(usageRaw['candidatesTokenCount']);
      final int? total = _asInt(usageRaw['totalTokenCount']);
      if (prompt != null || candidates != null || total != null) {
        final int p = prompt ?? 0;
        final int c = candidates ?? 0;
        usage = AiTokenUsage(
          promptTokens: p,
          completionTokens: c,
          totalTokens: total ?? (p + c),
        );
      }
    }

    return ParsedSseChunk(
      textDelta: textDelta,
      finishReason: finishReason,
      usage: usage,
    );
  }

  static ParsedSseChunk _parseAnthropicSseEvent(
    String? eventName,
    String data,
  ) {
    final Map<String, dynamic>? json = _tryDecodeMap(data);
    if (json == null) {
      return ParsedSseChunk.empty;
    }

    final String? type =
        (json['type'] is String ? json['type'] as String : null) ?? eventName;

    switch (type) {
      case 'message_start':
        final Object? messageRaw = json['message'];
        if (messageRaw is Map<String, dynamic>) {
          final Object? usageRaw = messageRaw['usage'];
          if (usageRaw is Map<String, dynamic>) {
            final int? inputTokens = _asInt(usageRaw['input_tokens']);
            return ParsedSseChunk(partialInputTokens: inputTokens);
          }
        }
        return ParsedSseChunk.empty;

      case 'content_block_delta':
        final Object? deltaRaw = json['delta'];
        if (deltaRaw is Map<String, dynamic> &&
            deltaRaw['type'] == 'text_delta') {
          final Object? text = deltaRaw['text'];
          if (text is String && text.isNotEmpty) {
            return ParsedSseChunk(textDelta: text);
          }
        }
        return ParsedSseChunk.empty;

      case 'message_delta':
        String? stopReason;
        final Object? deltaRaw = json['delta'];
        if (deltaRaw is Map<String, dynamic>) {
          final Object? stopRaw = deltaRaw['stop_reason'];
          if (stopRaw is String && stopRaw.isNotEmpty) {
            stopReason = stopRaw;
          }
        }
        int? outputTokens;
        final Object? usageRaw = json['usage'];
        if (usageRaw is Map<String, dynamic>) {
          outputTokens = _asInt(usageRaw['output_tokens']);
        }
        return ParsedSseChunk(
          finishReason: stopReason,
          partialOutputTokens: outputTokens,
        );

      case 'message_stop':
        return const ParsedSseChunk(isDone: true);

      case 'error':
        final ExtractedProviderError error = _extractErrorFromMap(json);
        return ParsedSseChunk(
          errorMessage: error.message ?? 'Anthropic stream error.',
          errorCode: error.code,
        );

      default:
        return ParsedSseChunk.empty;
    }
  }

  static List<AiModel> _parseOpenAiModels({
    required String providerId,
    required Object? decoded,
    required DateTime timestamp,
  }) {
    List<dynamic>? rawList;
    if (decoded is Map<String, dynamic> && decoded['data'] is List<dynamic>) {
      rawList = decoded['data'] as List<dynamic>;
    } else if (decoded is List<dynamic>) {
      rawList = decoded;
    }

    if (rawList == null) {
      return const <AiModel>[];
    }

    final List<AiModel> models = <AiModel>[];
    for (final Object? item in rawList) {
      if (item is! Map<String, dynamic>) {
        continue;
      }
      final Object? idRaw = item['id'];
      if (idRaw is! String || idRaw.trim().isEmpty) {
        continue;
      }
      final String modelId = idRaw.trim();
      final Object? nameRaw = item['name'];
      final String displayName =
          (nameRaw is String && nameRaw.trim().isNotEmpty)
              ? nameRaw.trim()
              : modelId;
      final int? contextWindow =
          _asInt(item['context_length']) ?? _asInt(item['context_window']);

      models.add(
        AiModel(
          id: '${providerId}_$modelId',
          providerId: providerId,
          modelId: modelId,
          displayName: displayName,
          supportsVision: _inferOpenAiVisionSupport(modelId, item),
          contextWindow: contextWindow,
          createdAt: timestamp,
        ),
      );
    }
    return models;
  }

  static List<AiModel> _parseGeminiModels({
    required String providerId,
    required Object? decoded,
    required DateTime timestamp,
  }) {
    if (decoded is! Map<String, dynamic>) {
      return const <AiModel>[];
    }
    final Object? modelsRaw = decoded['models'];
    if (modelsRaw is! List<dynamic>) {
      return const <AiModel>[];
    }

    final List<AiModel> models = <AiModel>[];
    for (final Object? item in modelsRaw) {
      if (item is! Map<String, dynamic>) {
        continue;
      }
      final Object? nameRaw = item['name'];
      if (nameRaw is! String || nameRaw.trim().isEmpty) {
        continue;
      }

      final Object? methodsRaw = item['supportedGenerationMethods'];
      if (methodsRaw is List<dynamic>) {
        final bool supportsGenerate = methodsRaw.any(
          (Object? method) => method == 'generateContent',
        );
        if (!supportsGenerate) {
          continue;
        }
      }

      final String modelId = normalizeGeminiModelId(nameRaw);
      final Object? displayNameRaw = item['displayName'];
      final String displayName =
          (displayNameRaw is String && displayNameRaw.trim().isNotEmpty)
              ? displayNameRaw.trim()
              : modelId;
      final int? contextWindow = _asInt(item['inputTokenLimit']);

      models.add(
        AiModel(
          id: '${providerId}_$modelId',
          providerId: providerId,
          modelId: modelId,
          displayName: displayName,
          supportsVision: _inferGeminiVisionSupport(modelId),
          contextWindow: contextWindow,
          createdAt: timestamp,
        ),
      );
    }
    return models;
  }

  static List<AiModel> _parseAnthropicModels({
    required String providerId,
    required Object? decoded,
    required DateTime timestamp,
  }) {
    if (decoded is! Map<String, dynamic>) {
      return const <AiModel>[];
    }
    final Object? dataRaw = decoded['data'];
    if (dataRaw is! List<dynamic>) {
      return const <AiModel>[];
    }

    final List<AiModel> models = <AiModel>[];
    for (final Object? item in dataRaw) {
      if (item is! Map<String, dynamic>) {
        continue;
      }
      final Object? idRaw = item['id'];
      if (idRaw is! String || idRaw.trim().isEmpty) {
        continue;
      }
      final String modelId = idRaw.trim();
      final Object? displayNameRaw = item['display_name'];
      final String displayName =
          (displayNameRaw is String && displayNameRaw.trim().isNotEmpty)
              ? displayNameRaw.trim()
              : modelId;

      models.add(
        AiModel(
          id: '${providerId}_$modelId',
          providerId: providerId,
          modelId: modelId,
          displayName: displayName,
          supportsVision: _inferAnthropicVisionSupport(modelId),
          contextWindow: _asInt(item['context_window']),
          createdAt: timestamp,
        ),
      );
    }
    return models;
  }

  static bool _inferOpenAiVisionSupport(
    String modelId,
    Map<String, dynamic> item,
  ) {
    final Object? architecture = item['architecture'];
    if (architecture is Map<String, dynamic>) {
      final Object? inputModalities = architecture['input_modalities'];
      if (inputModalities is List<dynamic> &&
          inputModalities.contains('image')) {
        return true;
      }
      final Object? modality = architecture['modality'];
      if (modality is String && modality.toLowerCase().contains('image')) {
        return true;
      }
    }

    final String lower = modelId.toLowerCase();
    return lower.contains('gpt-4o') ||
        lower.contains('gpt-4.1') ||
        lower.contains('gpt-4.5') ||
        lower.contains('gpt-5') ||
        lower.contains('vision') ||
        lower.contains('claude-3') ||
        lower.contains('claude-4') ||
        lower.contains('claude-sonnet-4') ||
        lower.contains('claude-opus-4') ||
        lower.contains('gemini-1.5') ||
        lower.contains('gemini-2') ||
        lower.contains('gemini-3') ||
        lower.contains('llava') ||
        lower.contains('pixtral') ||
        lower.contains('qwen2-vl') ||
        lower.contains('qwen2.5-vl') ||
        lower.contains('internvl') ||
        RegExp(r'\bo[134](?:-|$)').hasMatch(lower);
  }

  static bool _inferGeminiVisionSupport(String modelId) {
    final String lower = modelId.toLowerCase();
    return lower.contains('vision') ||
        lower.contains('gemini-1.5') ||
        lower.contains('gemini-2') ||
        lower.contains('gemini-3') ||
        lower.contains('gemini-exp') ||
        lower.contains('gemini-pro-latest') ||
        lower.contains('gemini-flash-latest');
  }

  static bool _inferAnthropicVisionSupport(String modelId) {
    final String lower = modelId.toLowerCase();
    return lower.contains('claude-3') ||
        lower.contains('claude-4') ||
        lower.contains('claude-sonnet-4') ||
        lower.contains('claude-opus-4') ||
        lower.contains('claude-haiku-4');
  }

  static ExtractedProviderError _extractErrorFromMap(
    Map<String, dynamic> map,
  ) {
    final Object? errorField = map['error'];
    if (errorField is Map<String, dynamic>) {
      final String? message = _asNonEmptyString(errorField['message']);
      final String? code = _asNonEmptyString(errorField['code']) ??
          _asNonEmptyString(errorField['type']) ??
          _asNonEmptyString(errorField['status']);
      return ExtractedProviderError(message: message, code: code);
    }
    if (errorField is String && errorField.trim().isNotEmpty) {
      return ExtractedProviderError(message: errorField.trim());
    }

    final String? topMessage = _asNonEmptyString(map['message']) ??
        _asNonEmptyString(map['detail']);
    final String? topCode =
        _asNonEmptyString(map['code']) ?? _asNonEmptyString(map['type']);
    return ExtractedProviderError(message: topMessage, code: topCode);
  }

  static Object? _decodeIfString(Object? value) {
    if (value is String) {
      final String trimmed = value.trim();
      if (trimmed.isEmpty) {
        return null;
      }
      try {
        return jsonDecode(trimmed);
      } on FormatException {
        return value;
      }
    }
    return value;
  }

  static Map<String, dynamic>? _tryDecodeMap(String jsonString) {
    try {
      final Object? decoded = jsonDecode(jsonString);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      return null;
    } on FormatException {
      return null;
    }
  }

  static int? _asInt(Object? value) {
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    if (value is String) {
      return int.tryParse(value);
    }
    return null;
  }

  static String? _asNonEmptyString(Object? value) {
    if (value is String) {
      final String trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }
    if (value is num) {
      return value.toString();
    }
    return null;
  }
}
