import 'package:flutter/foundation.dart';

import '../models/models.dart';
import 'ai_client_exception.dart';

/// Normalized events emitted by `AiClientService.streamChat`.
@immutable
sealed class AiStreamEvent {
  const AiStreamEvent();
}

/// Incremental text token delta emitted while the provider is streaming.
final class AiStreamTokenEvent extends AiStreamEvent {
  const AiStreamTokenEvent({
    required this.text,
  });

  final String text;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is AiStreamTokenEvent && other.text == text;
  }

  @override
  int get hashCode => text.hashCode;

  @override
  String toString() => 'AiStreamTokenEvent(textLength: ${text.length})';
}

/// Terminal event emitted when streaming completes successfully.
final class AiStreamDoneEvent extends AiStreamEvent {
  const AiStreamDoneEvent({
    required this.fullText,
    this.usage,
    this.finishReason,
  });

  final String fullText;
  final AiTokenUsage? usage;
  final String? finishReason;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is AiStreamDoneEvent &&
        other.fullText == fullText &&
        other.usage == usage &&
        other.finishReason == finishReason;
  }

  @override
  int get hashCode => Object.hash(fullText, usage, finishReason);

  @override
  String toString() {
    return 'AiStreamDoneEvent('
        'fullTextLength: ${fullText.length}, '
        'usage: $usage, '
        'finishReason: $finishReason'
        ')';
  }
}

/// Terminal event emitted when streaming fails or is cancelled.
final class AiStreamErrorEvent extends AiStreamEvent {
  const AiStreamErrorEvent({
    required this.error,
  });

  final AiClientException error;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is AiStreamErrorEvent && other.error == error;
  }

  @override
  int get hashCode => error.hashCode;

  @override
  String toString() => 'AiStreamErrorEvent(error: $error)';
}
