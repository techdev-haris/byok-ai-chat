import 'package:flutter/foundation.dart';

import 'message_role.dart';

/// Base64-encoded image payload prepared for multimodal AI requests.
@immutable
class AiImageAttachment {
  const AiImageAttachment({
    required this.mimeType,
    required this.base64Data,
    this.detail,
  });

  final String mimeType;
  final String base64Data;
  final String? detail;

  /// RFC 2397 data URI representation (`data:<mimeType>;base64,<data>`).
  String get dataUri => 'data:$mimeType;base64,$base64Data';

  AiImageAttachment copyWith({
    String? mimeType,
    String? base64Data,
    String? detail,
    bool clearDetail = false,
  }) {
    return AiImageAttachment(
      mimeType: mimeType ?? this.mimeType,
      base64Data: base64Data ?? this.base64Data,
      detail: clearDetail ? null : (detail ?? this.detail),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is AiImageAttachment &&
        other.mimeType == mimeType &&
        other.base64Data == base64Data &&
        other.detail == detail;
  }

  @override
  int get hashCode => Object.hash(mimeType, base64Data, detail);

  @override
  String toString() {
    return 'AiImageAttachment('
        'mimeType: $mimeType, '
        'base64Length: ${base64Data.length}, '
        'detail: $detail'
        ')';
  }
}

/// Provider-agnostic message input passed to an AI completion request.
@immutable
class AiChatMessageInput {
  const AiChatMessageInput({
    required this.role,
    required this.text,
    this.images = const <AiImageAttachment>[],
  });

  final MessageRole role;
  final String text;
  final List<AiImageAttachment> images;

  AiChatMessageInput copyWith({
    MessageRole? role,
    String? text,
    List<AiImageAttachment>? images,
  }) {
    return AiChatMessageInput(
      role: role ?? this.role,
      text: text ?? this.text,
      images: images ?? this.images,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is AiChatMessageInput &&
        other.role == role &&
        other.text == text &&
        listEquals(other.images, images);
  }

  @override
  int get hashCode => Object.hash(role, text, Object.hashAll(images));

  @override
  String toString() {
    return 'AiChatMessageInput('
        'role: ${role.name}, '
        'textLength: ${text.length}, '
        'imageCount: ${images.length}'
        ')';
  }
}

/// Normalized multimodal chat completion request shared across all providers.
@immutable
class AiChatRequest {
  const AiChatRequest({
    required this.modelId,
    required this.messages,
    this.systemPrompt,
    this.temperature = 0.7,
    this.maxTokens,
    this.topP,
    this.stopSequences,
  });

  final String modelId;
  final List<AiChatMessageInput> messages;
  final String? systemPrompt;
  final double temperature;
  final int? maxTokens;
  final double? topP;
  final List<String>? stopSequences;

  AiChatRequest copyWith({
    String? modelId,
    List<AiChatMessageInput>? messages,
    String? systemPrompt,
    bool clearSystemPrompt = false,
    double? temperature,
    int? maxTokens,
    bool clearMaxTokens = false,
    double? topP,
    bool clearTopP = false,
    List<String>? stopSequences,
    bool clearStopSequences = false,
  }) {
    return AiChatRequest(
      modelId: modelId ?? this.modelId,
      messages: messages ?? this.messages,
      systemPrompt:
          clearSystemPrompt ? null : (systemPrompt ?? this.systemPrompt),
      temperature: temperature ?? this.temperature,
      maxTokens: clearMaxTokens ? null : (maxTokens ?? this.maxTokens),
      topP: clearTopP ? null : (topP ?? this.topP),
      stopSequences:
          clearStopSequences ? null : (stopSequences ?? this.stopSequences),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is AiChatRequest &&
        other.modelId == modelId &&
        listEquals(other.messages, messages) &&
        other.systemPrompt == systemPrompt &&
        other.temperature == temperature &&
        other.maxTokens == maxTokens &&
        other.topP == topP &&
        listEquals(other.stopSequences, stopSequences);
  }

  @override
  int get hashCode {
    final List<String>? stops = stopSequences;
    return Object.hash(
      modelId,
      Object.hashAll(messages),
      systemPrompt,
      temperature,
      maxTokens,
      topP,
      stops == null ? null : Object.hashAll(stops),
    );
  }

  @override
  String toString() {
    return 'AiChatRequest('
        'modelId: $modelId, '
        'messageCount: ${messages.length}, '
        'hasSystemPrompt: ${systemPrompt != null && systemPrompt!.isNotEmpty}, '
        'temperature: $temperature, '
        'maxTokens: $maxTokens, '
        'topP: $topP, '
        'stopSequences: $stopSequences'
        ')';
  }
}

/// Token consumption metrics reported by an AI provider response.
@immutable
class AiTokenUsage {
  const AiTokenUsage({
    required this.promptTokens,
    required this.completionTokens,
    required this.totalTokens,
  });

  final int promptTokens;
  final int completionTokens;
  final int totalTokens;

  AiTokenUsage copyWith({
    int? promptTokens,
    int? completionTokens,
    int? totalTokens,
  }) {
    return AiTokenUsage(
      promptTokens: promptTokens ?? this.promptTokens,
      completionTokens: completionTokens ?? this.completionTokens,
      totalTokens: totalTokens ?? this.totalTokens,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is AiTokenUsage &&
        other.promptTokens == promptTokens &&
        other.completionTokens == completionTokens &&
        other.totalTokens == totalTokens;
  }

  @override
  int get hashCode => Object.hash(promptTokens, completionTokens, totalTokens);

  @override
  String toString() {
    return 'AiTokenUsage('
        'promptTokens: $promptTokens, '
        'completionTokens: $completionTokens, '
        'totalTokens: $totalTokens'
        ')';
  }
}

/// Outcome of a provider connectivity and authentication check.
@immutable
class ConnectionTestResult {
  const ConnectionTestResult({
    required this.isSuccess,
    required this.message,
    this.statusCode,
    this.latency,
    this.modelCount,
  });

  final bool isSuccess;
  final String message;
  final int? statusCode;
  final Duration? latency;
  final int? modelCount;

  ConnectionTestResult copyWith({
    bool? isSuccess,
    String? message,
    int? statusCode,
    bool clearStatusCode = false,
    Duration? latency,
    bool clearLatency = false,
    int? modelCount,
    bool clearModelCount = false,
  }) {
    return ConnectionTestResult(
      isSuccess: isSuccess ?? this.isSuccess,
      message: message ?? this.message,
      statusCode: clearStatusCode ? null : (statusCode ?? this.statusCode),
      latency: clearLatency ? null : (latency ?? this.latency),
      modelCount: clearModelCount ? null : (modelCount ?? this.modelCount),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is ConnectionTestResult &&
        other.isSuccess == isSuccess &&
        other.message == message &&
        other.statusCode == statusCode &&
        other.latency == latency &&
        other.modelCount == modelCount;
  }

  @override
  int get hashCode =>
      Object.hash(isSuccess, message, statusCode, latency, modelCount);

  @override
  String toString() {
    return 'ConnectionTestResult('
        'isSuccess: $isSuccess, '
        'message: $message, '
        'statusCode: $statusCode, '
        'latency: $latency, '
        'modelCount: $modelCount'
        ')';
  }
}
