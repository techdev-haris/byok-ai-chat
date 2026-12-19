import 'package:flutter/foundation.dart';

import '../../../core/models/models.dart';
import '../../../core/utils/image_processor.dart';

/// Unsent image attachment queued in the chat composer before sending.
@immutable
class PendingImageAttachment {
  const PendingImageAttachment({
    required this.id,
    required this.processed,
  });

  final String id;
  final ProcessedImageResult processed;

  PendingImageAttachment copyWith({
    String? id,
    ProcessedImageResult? processed,
  }) {
    return PendingImageAttachment(
      id: id ?? this.id,
      processed: processed ?? this.processed,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is PendingImageAttachment &&
        other.id == id &&
        other.processed == processed;
  }

  @override
  int get hashCode => Object.hash(id, processed);

  @override
  String toString() {
    return 'PendingImageAttachment(id: $id, processed: $processed)';
  }
}

/// Immutable state for the active chat workspace, composer attachments,
/// model selection, and live token streaming.
@immutable
class ChatState {
  const ChatState({
    this.activeSession,
    this.messages = const <ChatMessage>[],
    this.selectedProviderId,
    this.selectedModelId,
    this.draftSystemPrompt,
    this.draftTemperature = 0.7,
    this.pendingImages = const <PendingImageAttachment>[],
    this.isLoadingSession = false,
    this.isProcessingImages = false,
    this.isStreaming = false,
    this.streamingMessageId,
    this.streamingContent = '',
    this.errorMessage,
  });

  final ChatSession? activeSession;
  final List<ChatMessage> messages;
  final String? selectedProviderId;
  final String? selectedModelId;
  final String? draftSystemPrompt;
  final double draftTemperature;
  final List<PendingImageAttachment> pendingImages;
  final bool isLoadingSession;
  final bool isProcessingImages;
  final bool isStreaming;
  final String? streamingMessageId;
  final String streamingContent;
  final String? errorMessage;

  /// Active session's system prompt once persisted, or the unsent draft prompt.
  String? get effectiveSystemPrompt =>
      activeSession?.systemPrompt ?? draftSystemPrompt;

  /// Active session's temperature once persisted, or the unsent draft value.
  double get effectiveTemperature =>
      activeSession?.temperature ?? draftTemperature;

  /// Whether the current conversation contains any persisted messages.
  bool get hasMessages => messages.isNotEmpty;

  ChatState copyWith({
    ChatSession? activeSession,
    bool clearActiveSession = false,
    List<ChatMessage>? messages,
    String? selectedProviderId,
    bool clearSelectedProviderId = false,
    String? selectedModelId,
    bool clearSelectedModelId = false,
    String? draftSystemPrompt,
    bool clearDraftSystemPrompt = false,
    double? draftTemperature,
    List<PendingImageAttachment>? pendingImages,
    bool? isLoadingSession,
    bool? isProcessingImages,
    bool? isStreaming,
    String? streamingMessageId,
    bool clearStreamingMessageId = false,
    String? streamingContent,
    String? errorMessage,
    bool clearErrorMessage = false,
  }) {
    return ChatState(
      activeSession:
          clearActiveSession ? null : (activeSession ?? this.activeSession),
      messages: messages ?? this.messages,
      selectedProviderId: clearSelectedProviderId
          ? null
          : (selectedProviderId ?? this.selectedProviderId),
      selectedModelId: clearSelectedModelId
          ? null
          : (selectedModelId ?? this.selectedModelId),
      draftSystemPrompt: clearDraftSystemPrompt
          ? null
          : (draftSystemPrompt ?? this.draftSystemPrompt),
      draftTemperature: draftTemperature ?? this.draftTemperature,
      pendingImages: pendingImages ?? this.pendingImages,
      isLoadingSession: isLoadingSession ?? this.isLoadingSession,
      isProcessingImages: isProcessingImages ?? this.isProcessingImages,
      isStreaming: isStreaming ?? this.isStreaming,
      streamingMessageId: clearStreamingMessageId
          ? null
          : (streamingMessageId ?? this.streamingMessageId),
      streamingContent: streamingContent ?? this.streamingContent,
      errorMessage:
          clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is ChatState &&
        other.activeSession == activeSession &&
        listEquals(other.messages, messages) &&
        other.selectedProviderId == selectedProviderId &&
        other.selectedModelId == selectedModelId &&
        other.draftSystemPrompt == draftSystemPrompt &&
        other.draftTemperature == draftTemperature &&
        listEquals(other.pendingImages, pendingImages) &&
        other.isLoadingSession == isLoadingSession &&
        other.isProcessingImages == isProcessingImages &&
        other.isStreaming == isStreaming &&
        other.streamingMessageId == streamingMessageId &&
        other.streamingContent == streamingContent &&
        other.errorMessage == errorMessage;
  }

  @override
  int get hashCode => Object.hash(
        activeSession,
        Object.hashAll(messages),
        selectedProviderId,
        selectedModelId,
        draftSystemPrompt,
        draftTemperature,
        Object.hashAll(pendingImages),
        isLoadingSession,
        isProcessingImages,
        isStreaming,
        streamingMessageId,
        streamingContent,
        errorMessage,
      );

  @override
  String toString() {
    return 'ChatState('
        'activeSessionId: ${activeSession?.id}, '
        'messageCount: ${messages.length}, '
        'selectedProviderId: $selectedProviderId, '
        'selectedModelId: $selectedModelId, '
        'pendingImageCount: ${pendingImages.length}, '
        'isLoadingSession: $isLoadingSession, '
        'isProcessingImages: $isProcessingImages, '
        'isStreaming: $isStreaming, '
        'streamingMessageId: $streamingMessageId, '
        'streamingContentLength: ${streamingContent.length}, '
        'hasError: ${errorMessage != null}'
        ')';
  }
}
