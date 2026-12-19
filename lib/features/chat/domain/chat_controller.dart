import 'dart:async';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/database_exception.dart';
import '../../../core/models/models.dart';
import '../../../core/network/network.dart';
import '../../../core/utils/image_processor.dart';
import '../../history/data/chat_history_repository.dart';
import '../../history/domain/history_controller.dart';
import '../../providers/domain/providers_controller.dart';
import 'chat_state.dart';

/// Orchestrates active chat sessions, provider/model selection, multimodal
/// image staging, real-time SSE token streaming, cancellation, and retries.
class ChatController extends Notifier<ChatState> {
  static const int maxPendingImages = 4;
  static const int _maxGeneratedTitleLength = 48;
  static const Uuid _uuid = Uuid();

  CancelToken? _activeCancelToken;
  StreamSubscription<AiStreamEvent>? _streamSubscription;
  int _streamGeneration = 0;
  bool _isFinalizingStream = false;
  bool _isSending = false;
  String? _activeStreamingMessageId;
  String _activeStreamingContent = '';

  ChatHistoryRepository get _historyRepository =>
      ref.read(chatHistoryRepositoryProvider);

  AiClientService get _aiClientService => ref.read(aiClientServiceProvider);

  ImageProcessor get _imageProcessor => ref.read(imageProcessorProvider);

  @override
  ChatState build() {
    ref.listen<AsyncValue<List<ProviderWithModels>>>(
      providersControllerProvider,
      (
        AsyncValue<List<ProviderWithModels>>? previous,
        AsyncValue<List<ProviderWithModels>> next,
      ) {
        final List<ProviderWithModels>? providers = next.valueOrNull;
        if (providers != null) {
          _reconcileProviderSelection(providers);
        }
      },
    );

    final ChatHistoryRepository historyRepository = _historyRepository;
    ref.onDispose(() {
      final String? streamingMessageId = _activeStreamingMessageId;
      final String partialContent = _activeStreamingContent;
      final bool wasFinalizing = _isFinalizingStream;
      _activeStreamingMessageId = null;
      _activeStreamingContent = '';
      _streamGeneration++;
      _cancelActiveStreamSync();
      if (streamingMessageId != null && !wasFinalizing) {
        unawaited(
          _cleanupInterruptedAssistantMessage(
            repository: historyRepository,
            assistantMessageId: streamingMessageId,
            partialContent: partialContent,
            syncHistory: false,
          ),
        );
      }
    });

    final List<ProviderWithModels>? initialProviders =
        ref.read(providersControllerProvider).valueOrNull;
    if (initialProviders != null) {
      final _ResolvedSelection resolved = _resolveSelection(
        providers: initialProviders,
        preferredProviderId: null,
        preferredModelId: null,
      );
      return ChatState(
        selectedProviderId: resolved.providerId,
        selectedModelId: resolved.modelId,
      );
    }

    return const ChatState();
  }

  /// Starts a fresh, unsaved conversation while keeping the currently selected
  /// provider and model.
  void startNewChat() {
    _abortAndCleanUpActiveStream();

    final List<PendingImageAttachment> discardedImages =
        List<PendingImageAttachment>.of(state.pendingImages);

    state = ChatState(
      selectedProviderId: state.selectedProviderId,
      selectedModelId: state.selectedModelId,
      draftTemperature: 0.7,
    );

    if (discardedImages.isNotEmpty) {
      unawaited(_deletePendingImageFiles(discardedImages));
    }
  }

  /// Loads a persisted chat session and its ordered message history from SQLite.
  Future<void> loadChat(String chatId) async {
    _abortAndCleanUpActiveStream();
    final int loadGeneration = _streamGeneration;

    final List<PendingImageAttachment> discardedImages =
        List<PendingImageAttachment>.of(state.pendingImages);

    state = state.copyWith(
      isLoadingSession: true,
      isStreaming: false,
      clearStreamingMessageId: true,
      streamingContent: '',
      pendingImages: const <PendingImageAttachment>[],
      clearErrorMessage: true,
    );

    if (discardedImages.isNotEmpty) {
      unawaited(_deletePendingImageFiles(discardedImages));
    }

    try {
      final ChatSession? session = await _historyRepository.getChatById(chatId);
      if (loadGeneration != _streamGeneration) {
        return;
      }
      if (session == null) {
        state = state.copyWith(
          isLoadingSession: false,
          errorMessage: 'Conversation could not be found.',
        );
        return;
      }

      final List<ChatMessage> messages =
          await _historyRepository.getMessagesForChat(chatId);
      if (loadGeneration != _streamGeneration) {
        return;
      }

      final List<ProviderWithModels>? providers =
          ref.read(providersControllerProvider).valueOrNull;
      final _ResolvedSelection selection = providers == null
          ? _ResolvedSelection(
              providerId: session.providerId ?? state.selectedProviderId,
              modelId: session.modelId ?? state.selectedModelId,
            )
          : _resolveSelection(
              providers: providers,
              preferredProviderId: session.providerId,
              preferredModelId: session.modelId,
              fallbackProviderId: state.selectedProviderId,
              fallbackModelId: state.selectedModelId,
            );

      state = ChatState(
        activeSession: session,
        messages: messages,
        selectedProviderId: selection.providerId,
        selectedModelId: selection.modelId,
        draftSystemPrompt: session.systemPrompt,
        draftTemperature: session.temperature,
      );
    } on AppDatabaseException catch (error) {
      if (loadGeneration == _streamGeneration) {
        state = state.copyWith(
          isLoadingSession: false,
          errorMessage: error.message,
        );
      }
    } catch (_) {
      if (loadGeneration == _streamGeneration) {
        state = state.copyWith(
          isLoadingSession: false,
          errorMessage: 'Failed to load conversation.',
        );
      }
    }
  }

  /// Resets the workspace if the deleted [chatId] is currently active.
  Future<void> handleChatDeleted(String chatId) async {
    if (state.activeSession?.id == chatId) {
      startNewChat();
    }
  }

  /// Updates the active provider and model selection, persisting the override
  /// on the active session when one already exists.
  Future<void> selectProviderAndModel({
    required String providerId,
    required String modelId,
  }) async {
    final String trimmedProviderId = providerId.trim();
    final String trimmedModelId = modelId.trim();
    if (trimmedProviderId.isEmpty || trimmedModelId.isEmpty) {
      return;
    }

    state = state.copyWith(
      selectedProviderId: trimmedProviderId,
      selectedModelId: trimmedModelId,
      clearErrorMessage: true,
    );

    final ChatSession? session = state.activeSession;
    if (session == null) {
      return;
    }

    try {
      final ChatSession updated = await _historyRepository.updateChatSettings(
        chatId: session.id,
        providerId: trimmedProviderId,
        modelId: trimmedModelId,
      );
      if (state.activeSession?.id == updated.id) {
        state = state.copyWith(activeSession: updated);
      }
      await _syncHistoryQuietly();
    } on AppDatabaseException catch (error) {
      state = state.copyWith(errorMessage: error.message);
    } catch (_) {
      state = state.copyWith(
        errorMessage: 'Failed to save model selection for this conversation.',
      );
    }
  }

  /// Updates system prompt and sampling temperature for the current draft or
  /// active persisted chat session.
  Future<void> updateChatSettings({
    String? systemPrompt,
    bool clearSystemPrompt = false,
    required double temperature,
  }) async {
    final double clampedTemperature = temperature.clamp(0.0, 2.0).toDouble();
    final String? normalizedPrompt =
        clearSystemPrompt ? null : _normalizeOptionalText(systemPrompt);
    final bool shouldClearPrompt =
        clearSystemPrompt || normalizedPrompt == null;

    state = state.copyWith(
      draftSystemPrompt: normalizedPrompt,
      clearDraftSystemPrompt: shouldClearPrompt,
      draftTemperature: clampedTemperature,
      clearErrorMessage: true,
    );

    final ChatSession? session = state.activeSession;
    if (session == null) {
      return;
    }

    try {
      final ChatSession updated = await _historyRepository.updateChatSettings(
        chatId: session.id,
        systemPrompt: normalizedPrompt,
        clearSystemPrompt: shouldClearPrompt,
        temperature: clampedTemperature,
      );
      if (state.activeSession?.id == updated.id) {
        state = state.copyWith(
          activeSession: updated,
          draftSystemPrompt: updated.systemPrompt,
          clearDraftSystemPrompt: updated.systemPrompt == null,
          draftTemperature: updated.temperature,
        );
      }
      await _syncHistoryQuietly();
    } on AppDatabaseException catch (error) {
      state = state.copyWith(errorMessage: error.message);
    } catch (_) {
      state = state.copyWith(
        errorMessage: 'Failed to save conversation settings.',
      );
    }
  }

  /// Compresses and stages a picked image file for the next outgoing message.
  Future<void> addImageFile(File file) async {
    if (state.pendingImages.length >= maxPendingImages) {
      state = state.copyWith(
        errorMessage:
            'You can attach up to $maxPendingImages images per message.',
      );
      return;
    }

    state = state.copyWith(
      isProcessingImages: true,
      clearErrorMessage: true,
    );

    try {
      final ProcessedImageResult processed =
          await _imageProcessor.compressAndPersistImage(file);

      if (state.pendingImages.length >= maxPendingImages) {
        await _imageProcessor.deleteLocalImageFiles(
          localPath: processed.localPath,
          thumbnailPath: processed.thumbnailPath,
        );
        state = state.copyWith(
          isProcessingImages: false,
          errorMessage:
              'You can attach up to $maxPendingImages images per message.',
        );
        return;
      }

      final PendingImageAttachment attachment = PendingImageAttachment(
        id: _uuid.v4(),
        processed: processed,
      );

      state = state.copyWith(
        pendingImages: <PendingImageAttachment>[
          ...state.pendingImages,
          attachment,
        ],
        isProcessingImages: false,
      );
    } on ImageProcessingException catch (error) {
      state = state.copyWith(
        isProcessingImages: false,
        errorMessage: error.message,
      );
    } catch (_) {
      state = state.copyWith(
        isProcessingImages: false,
        errorMessage: 'Failed to process the selected image.',
      );
    }
  }

  /// Removes a single staged attachment and deletes its temporary local files.
  Future<void> removePendingImage(String attachmentId) async {
    final PendingImageAttachment? target = state.pendingImages.firstWhereOrNull(
      (PendingImageAttachment item) => item.id == attachmentId,
    );
    if (target == null) {
      return;
    }

    final List<PendingImageAttachment> remaining = state.pendingImages
        .where((PendingImageAttachment item) => item.id != attachmentId)
        .toList(growable: false);

    state = state.copyWith(pendingImages: remaining);

    await _imageProcessor.deleteLocalImageFiles(
      localPath: target.processed.localPath,
      thumbnailPath: target.processed.thumbnailPath,
    );
  }

  /// Clears all staged composer attachments.
  ///
  /// Pass `deleteFiles: false` when ownership of the persisted image files has
  /// been transferred to a saved `ChatMessage`.
  Future<void> clearPendingImages({bool deleteFiles = true}) async {
    final List<PendingImageAttachment> existing =
        List<PendingImageAttachment>.of(state.pendingImages);
    if (existing.isEmpty) {
      return;
    }

    state = state.copyWith(pendingImages: const <PendingImageAttachment>[]);

    if (deleteFiles) {
      await _deletePendingImageFiles(existing);
    }
  }

  /// Persists the user's message and streams an assistant reply from the
  /// currently selected provider and model.
  ///
  /// Returns `true` when the user message was accepted and persisted, or
  /// `false` if sending was rejected (e.g. no provider/model configured or an
  /// error occurred before persisting the message).
  Future<bool> sendMessage(String rawText) async {
    if (_isSending || state.isStreaming || state.isProcessingImages) {
      return false;
    }

    final String trimmedText = rawText.trim();
    final List<PendingImageAttachment> attachments =
        List<PendingImageAttachment>.of(state.pendingImages);
    if (trimmedText.isEmpty && attachments.isEmpty) {
      return false;
    }

    final _ResolvedProviderTarget? target = _resolveActiveProviderTarget();
    if (target == null) {
      return false;
    }

    _isSending = true;
    final int generation = ++_streamGeneration;
    bool messagePersisted = false;

    state = state.copyWith(clearErrorMessage: true);

    try {
      ChatSession session;
      if (state.activeSession == null) {
        session = await _historyRepository.createChat(
          title: _generateChatTitle(trimmedText),
          systemPrompt: state.draftSystemPrompt,
          temperature: state.draftTemperature,
          providerId: target.provider.id,
          modelId: target.modelId,
        );
        if (generation != _streamGeneration) {
          return false;
        }
      } else {
        session = state.activeSession!;
      }

      final List<ProcessedImageResult> processedImages = attachments
          .map((PendingImageAttachment item) => item.processed)
          .toList(growable: false);

      final ChatMessage userMessage = await _historyRepository.appendMessage(
        chatId: session.id,
        role: MessageRole.user,
        content: trimmedText,
        images: processedImages,
      );
      messagePersisted = true;
      if (generation != _streamGeneration) {
        unawaited(_syncHistoryQuietly());
        return true;
      }

      final ChatSession updatedSession =
          (await _historyRepository.getChatById(session.id)) ?? session;
      if (generation != _streamGeneration) {
        unawaited(_syncHistoryQuietly());
        return true;
      }

      final List<ChatMessage> messagesWithUser = <ChatMessage>[
        ...state.messages,
        userMessage,
      ];

      state = state.copyWith(
        activeSession: updatedSession,
        messages: messagesWithUser,
        pendingImages: const <PendingImageAttachment>[],
        draftSystemPrompt: updatedSession.systemPrompt,
        clearDraftSystemPrompt: updatedSession.systemPrompt == null,
        draftTemperature: updatedSession.temperature,
      );

      unawaited(_syncHistoryQuietly());

      await _streamAssistantReply(
        generation: generation,
        session: updatedSession,
        provider: target.provider,
        modelId: target.modelId,
        historyMessages: messagesWithUser,
        strictImageMessageId: userMessage.id,
      );
      return true;
    } on AppDatabaseException catch (error) {
      if (generation == _streamGeneration) {
        state = state.copyWith(errorMessage: error.message);
      }
      return messagePersisted;
    } catch (_) {
      if (generation == _streamGeneration) {
        state = state.copyWith(
          errorMessage: 'Unable to send message. Please try again.',
        );
      }
      return messagePersisted;
    } finally {
      _isSending = false;
    }
  }

  /// Cancels an active completion stream and preserves any partial response
  /// already received.
  Future<void> stopGenerating() async {
    if (!state.isStreaming) {
      return;
    }

    if (_isFinalizingStream) {
      final CancelToken? cancelToken = _activeCancelToken;
      _activeCancelToken = null;
      if (cancelToken != null && !cancelToken.isCancelled) {
        cancelToken.cancel('Generation stopped by user.');
      }
      return;
    }

    final String? streamingMessageId = state.streamingMessageId;
    final String partialContent = state.streamingContent;
    final int generation = ++_streamGeneration;
    _activeStreamingMessageId = null;
    _activeStreamingContent = '';

    final CancelToken? cancelToken = _activeCancelToken;
    _activeCancelToken = null;
    if (cancelToken != null && !cancelToken.isCancelled) {
      cancelToken.cancel('Generation stopped by user.');
    }

    final StreamSubscription<AiStreamEvent>? subscription = _streamSubscription;
    _streamSubscription = null;
    if (subscription != null) {
      await subscription.cancel();
    }

    if (streamingMessageId != null) {
      await _finalizeCancelledStream(
        generation: generation,
        assistantMessageId: streamingMessageId,
        partialContent: partialContent,
      );
    } else {
      state = state.copyWith(
        isStreaming: false,
        clearStreamingMessageId: true,
        streamingContent: '',
      );
    }
  }

  /// Retries the latest conversation turn by removing a trailing errored (or
  /// cancelled/empty) assistant message and re-streaming a fresh response.
  Future<void> retryLastMessage() async {
    if (_isSending || state.isStreaming || state.isLoadingSession) {
      return;
    }

    final ChatSession? session = state.activeSession;
    if (session == null || state.messages.isEmpty) {
      return;
    }

    final _ResolvedProviderTarget? target = _resolveActiveProviderTarget();
    if (target == null) {
      return;
    }

    _isSending = true;
    final int generation = ++_streamGeneration;

    state = state.copyWith(clearErrorMessage: true);

    try {
      List<ChatMessage> workingMessages = List<ChatMessage>.of(state.messages);
      final ChatMessage lastMessage = workingMessages.last;

      if (lastMessage.role == MessageRole.assistant) {
        final bool canReplaceAssistant = lastMessage.errorMessage != null ||
            lastMessage.finishReason == 'cancelled' ||
            lastMessage.content.trim().isEmpty;
        if (canReplaceAssistant) {
          await _historyRepository.deleteMessage(lastMessage.id);
          if (generation != _streamGeneration) {
            unawaited(_syncHistoryQuietly());
            return;
          }
          workingMessages = workingMessages
              .where((ChatMessage msg) => msg.id != lastMessage.id)
              .toList(growable: false);
          state = state.copyWith(messages: workingMessages);
        }
      }

      final ChatMessage? lastUserMessage = workingMessages.lastWhereOrNull(
        (ChatMessage msg) => msg.role == MessageRole.user,
      );
      if (lastUserMessage == null) {
        state = state.copyWith(
          errorMessage: 'There is no user message to retry.',
        );
        return;
      }

      final int lastUserIndex = workingMessages.lastIndexOf(lastUserMessage);
      final List<ChatMessage> requestHistory =
          workingMessages.sublist(0, lastUserIndex + 1);

      await _streamAssistantReply(
        generation: generation,
        session: session,
        provider: target.provider,
        modelId: target.modelId,
        historyMessages: requestHistory,
        strictImageMessageId: lastUserMessage.id,
      );
    } on AppDatabaseException catch (error) {
      if (generation == _streamGeneration) {
        state = state.copyWith(errorMessage: error.message);
      }
    } catch (_) {
      if (generation == _streamGeneration) {
        state = state.copyWith(
          errorMessage: 'Unable to retry the last message. Please try again.',
        );
      }
    } finally {
      _isSending = false;
    }
  }

  /// Dismisses the current transient error banner/message.
  void clearError() {
    if (state.errorMessage != null) {
      state = state.copyWith(clearErrorMessage: true);
    }
  }

  Future<void> _streamAssistantReply({
    required int generation,
    required ChatSession session,
    required AiProvider provider,
    required String modelId,
    required List<ChatMessage> historyMessages,
    required String strictImageMessageId,
  }) async {
    final AiChatRequest request;
    try {
      request = await _buildChatRequest(
        modelId: modelId,
        historyMessages: historyMessages,
        strictImageMessageId: strictImageMessageId,
      );
    } on ImageProcessingException catch (error) {
      if (generation == _streamGeneration) {
        state = state.copyWith(errorMessage: error.message);
      }
      return;
    }

    if (generation != _streamGeneration) {
      return;
    }

    if (request.messages.isEmpty) {
      state = state.copyWith(
        errorMessage:
            'Cannot send an empty message. Enter text or attach an image and try again.',
      );
      return;
    }

    final ChatMessage assistantPlaceholder =
        await _historyRepository.appendMessage(
      chatId: session.id,
      role: MessageRole.assistant,
      content: '',
    );

    if (generation != _streamGeneration) {
      unawaited(
        _cleanupInterruptedAssistantMessage(
          repository: _historyRepository,
          assistantMessageId: assistantPlaceholder.id,
          partialContent: '',
          syncHistory: true,
        ),
      );
      return;
    }

    final StreamSubscription<AiStreamEvent>? existingSubscription =
        _streamSubscription;
    _streamSubscription = null;
    if (existingSubscription != null) {
      await existingSubscription.cancel();
    }

    if (generation != _streamGeneration) {
      unawaited(
        _cleanupInterruptedAssistantMessage(
          repository: _historyRepository,
          assistantMessageId: assistantPlaceholder.id,
          partialContent: '',
          syncHistory: true,
        ),
      );
      return;
    }

    final List<ChatMessage> messagesWithPlaceholder = <ChatMessage>[
      ...state.messages,
      assistantPlaceholder,
    ];

    _isFinalizingStream = false;
    _activeStreamingMessageId = assistantPlaceholder.id;
    _activeStreamingContent = '';

    final CancelToken cancelToken = CancelToken();
    _activeCancelToken = cancelToken;

    state = state.copyWith(
      messages: messagesWithPlaceholder,
      isStreaming: true,
      streamingMessageId: assistantPlaceholder.id,
      streamingContent: '',
      clearErrorMessage: true,
    );

    final Stream<AiStreamEvent> stream = _aiClientService.streamChat(
      provider: provider,
      request: request,
      cancelToken: cancelToken,
    );

    final StringBuffer contentBuffer = StringBuffer();
    bool terminalEventHandled = false;

    _streamSubscription = stream.listen(
      (AiStreamEvent event) {
        if (generation != _streamGeneration) {
          return;
        }

        switch (event) {
          case AiStreamTokenEvent(:final String text):
            contentBuffer.write(text);
            final String updatedContent = contentBuffer.toString();
            _activeStreamingContent = updatedContent;
            state = state.copyWith(
              streamingContent: updatedContent,
            );
          case AiStreamDoneEvent(
              :final String fullText,
              :final AiTokenUsage? usage,
              :final String? finishReason,
            ):
            terminalEventHandled = true;
            final String resolvedText =
                fullText.isNotEmpty ? fullText : contentBuffer.toString();
            unawaited(
              _finalizeCompletedStream(
                generation: generation,
                assistantMessageId: assistantPlaceholder.id,
                content: resolvedText,
                tokensUsed: usage?.totalTokens,
                finishReason: finishReason,
              ),
            );
          case AiStreamErrorEvent(:final AiClientException error):
            terminalEventHandled = true;
            final String partial = contentBuffer.toString();
            if (error.isCancelled) {
              unawaited(
                _finalizeCancelledStream(
                  generation: generation,
                  assistantMessageId: assistantPlaceholder.id,
                  partialContent: partial,
                ),
              );
            } else {
              unawaited(
                _finalizeErroredStream(
                  generation: generation,
                  assistantMessageId: assistantPlaceholder.id,
                  partialContent: partial,
                  errorMessage: error.message,
                ),
              );
            }
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (generation != _streamGeneration || terminalEventHandled) {
          return;
        }
        terminalEventHandled = true;
        final String message = error is AiClientException
            ? error.message
            : 'An unexpected error occurred while streaming the response.';
        unawaited(
          _finalizeErroredStream(
            generation: generation,
            assistantMessageId: assistantPlaceholder.id,
            partialContent: contentBuffer.toString(),
            errorMessage: message,
          ),
        );
      },
      onDone: () {
        if (generation != _streamGeneration || terminalEventHandled) {
          return;
        }
        terminalEventHandled = true;
        final String accumulated = contentBuffer.toString();
        if (cancelToken.isCancelled) {
          unawaited(
            _finalizeCancelledStream(
              generation: generation,
              assistantMessageId: assistantPlaceholder.id,
              partialContent: accumulated,
            ),
          );
        } else {
          unawaited(
            _finalizeCompletedStream(
              generation: generation,
              assistantMessageId: assistantPlaceholder.id,
              content: accumulated,
            ),
          );
        }
      },
      cancelOnError: true,
    );
  }

  Future<void> _finalizeCompletedStream({
    required int generation,
    required String assistantMessageId,
    required String content,
    int? tokensUsed,
    String? finishReason,
  }) async {
    if (_isFinalizingStream || generation != _streamGeneration) {
      return;
    }
    _isFinalizingStream = true;
    _activeStreamingMessageId = null;
    _activeStreamingContent = '';
    await _disposeStreamHandles();

    try {
      final ChatMessage updatedMessage = await _historyRepository.updateMessage(
        messageId: assistantMessageId,
        content: content,
        tokensUsed: tokensUsed,
        finishReason: finishReason,
        clearErrorMessage: true,
      );

      if (generation != _streamGeneration) {
        return;
      }

      final ChatSession? refreshedSession = state.activeSession == null
          ? null
          : await _historyRepository.getChatById(state.activeSession!.id);

      if (generation != _streamGeneration) {
        return;
      }

      state = state.copyWith(
        activeSession: refreshedSession ?? state.activeSession,
        messages: _replaceMessage(state.messages, updatedMessage),
        isStreaming: false,
        clearStreamingMessageId: true,
        streamingContent: '',
      );
      await _syncHistoryQuietly();
    } catch (_) {
      if (generation == _streamGeneration) {
        state = state.copyWith(
          isStreaming: false,
          clearStreamingMessageId: true,
          streamingContent: '',
          errorMessage: 'Response completed, but failed to save to history.',
        );
      }
    } finally {
      _isFinalizingStream = false;
    }
  }

  Future<void> _finalizeCancelledStream({
    required int generation,
    required String assistantMessageId,
    required String partialContent,
  }) async {
    if (_isFinalizingStream || generation != _streamGeneration) {
      return;
    }
    _isFinalizingStream = true;
    _activeStreamingMessageId = null;
    _activeStreamingContent = '';
    await _disposeStreamHandles();

    try {
      final List<ChatMessage> updatedMessages;
      if (partialContent.trim().isEmpty) {
        await _historyRepository.deleteMessage(assistantMessageId);
        updatedMessages = state.messages
            .where((ChatMessage msg) => msg.id != assistantMessageId)
            .toList(growable: false);
      } else {
        final ChatMessage persisted = await _historyRepository.updateMessage(
          messageId: assistantMessageId,
          content: partialContent,
          finishReason: 'cancelled',
          clearErrorMessage: true,
        );
        updatedMessages = _replaceMessage(state.messages, persisted);
      }

      if (generation != _streamGeneration) {
        return;
      }

      final ChatSession? refreshedSession = state.activeSession == null
          ? null
          : await _historyRepository.getChatById(state.activeSession!.id);

      if (generation != _streamGeneration) {
        return;
      }

      state = state.copyWith(
        activeSession: refreshedSession ?? state.activeSession,
        messages: updatedMessages,
        isStreaming: false,
        clearStreamingMessageId: true,
        streamingContent: '',
      );
      await _syncHistoryQuietly();
    } catch (_) {
      if (generation == _streamGeneration) {
        state = state.copyWith(
          isStreaming: false,
          clearStreamingMessageId: true,
          streamingContent: '',
        );
      }
    } finally {
      _isFinalizingStream = false;
    }
  }

  Future<void> _finalizeErroredStream({
    required int generation,
    required String assistantMessageId,
    required String partialContent,
    required String errorMessage,
  }) async {
    if (_isFinalizingStream || generation != _streamGeneration) {
      return;
    }
    _isFinalizingStream = true;
    _activeStreamingMessageId = null;
    _activeStreamingContent = '';
    await _disposeStreamHandles();

    try {
      final ChatMessage persisted = await _historyRepository.updateMessage(
        messageId: assistantMessageId,
        content: partialContent,
        errorMessage: errorMessage,
      );

      if (generation != _streamGeneration) {
        return;
      }

      final ChatSession? refreshedSession = state.activeSession == null
          ? null
          : await _historyRepository.getChatById(state.activeSession!.id);

      if (generation != _streamGeneration) {
        return;
      }

      state = state.copyWith(
        activeSession: refreshedSession ?? state.activeSession,
        messages: _replaceMessage(state.messages, persisted),
        isStreaming: false,
        clearStreamingMessageId: true,
        streamingContent: '',
        errorMessage: errorMessage,
      );
      await _syncHistoryQuietly();
    } catch (_) {
      if (generation == _streamGeneration) {
        state = state.copyWith(
          isStreaming: false,
          clearStreamingMessageId: true,
          streamingContent: '',
          errorMessage: errorMessage,
        );
      }
    } finally {
      _isFinalizingStream = false;
    }
  }

  Future<AiChatRequest> _buildChatRequest({
    required String modelId,
    required List<ChatMessage> historyMessages,
    required String strictImageMessageId,
  }) async {
    final List<AiChatMessageInput> requestMessages = <AiChatMessageInput>[];

    for (final ChatMessage message in historyMessages) {
      if (message.role == MessageRole.system) {
        continue;
      }

      final bool isErroredEmptyAssistant =
          message.role == MessageRole.assistant &&
              message.errorMessage != null &&
              message.content.trim().isEmpty;
      if (isErroredEmptyAssistant) {
        continue;
      }

      final List<AiImageAttachment> encodedImages = <AiImageAttachment>[];
      final bool isStrictMessage = message.id == strictImageMessageId;

      for (final ChatMessageImage image in message.images) {
        try {
          final AiImageAttachment attachment =
              await _imageProcessor.encodeFileToAttachment(
            image.localPath,
            mimeType: image.mimeType,
          );
          encodedImages.add(attachment);
        } on ImageProcessingException {
          if (isStrictMessage) {
            rethrow;
          }
          // Historical attachments removed externally from disk are skipped so
          // older conversations remain resumable.
        }
      }

      if (message.content.isEmpty && encodedImages.isEmpty) {
        continue;
      }

      requestMessages.add(
        AiChatMessageInput(
          role: message.role,
          text: message.content,
          images: encodedImages,
        ),
      );
    }

    return AiChatRequest(
      modelId: modelId,
      messages: requestMessages,
      systemPrompt: state.effectiveSystemPrompt,
      temperature: state.effectiveTemperature,
    );
  }

  _ResolvedProviderTarget? _resolveActiveProviderTarget() {
    final List<ProviderWithModels>? providers =
        ref.read(providersControllerProvider).valueOrNull;

    if (providers == null || providers.isEmpty) {
      state = state.copyWith(
        errorMessage:
            'No AI provider is configured yet. Add a provider and API key in Provider Settings.',
      );
      return null;
    }

    final _ResolvedSelection resolved = _resolveSelection(
      providers: providers,
      preferredProviderId: state.selectedProviderId,
      preferredModelId: state.selectedModelId,
    );

    if (resolved.providerId != state.selectedProviderId ||
        resolved.modelId != state.selectedModelId) {
      state = state.copyWith(
        selectedProviderId: resolved.providerId,
        clearSelectedProviderId: resolved.providerId == null,
        selectedModelId: resolved.modelId,
        clearSelectedModelId: resolved.modelId == null,
      );
    }

    final ProviderWithModels? providerEntry = providers.firstWhereOrNull(
      (ProviderWithModels item) => item.provider.id == resolved.providerId,
    );
    if (providerEntry == null) {
      state = state.copyWith(
        errorMessage:
            'Please select a valid AI provider before sending a message.',
      );
      return null;
    }

    final String? modelId = resolved.modelId;
    if (modelId == null || modelId.isEmpty) {
      state = state.copyWith(
        errorMessage:
            'No models are available for ${providerEntry.provider.name}. Fetch or add a model in Provider Settings.',
      );
      return null;
    }

    return _ResolvedProviderTarget(
      provider: providerEntry.provider,
      modelId: modelId,
    );
  }

  void _reconcileProviderSelection(List<ProviderWithModels> providers) {
    final _ResolvedSelection resolved = _resolveSelection(
      providers: providers,
      preferredProviderId: state.selectedProviderId,
      preferredModelId: state.selectedModelId,
    );

    if (resolved.providerId != state.selectedProviderId ||
        resolved.modelId != state.selectedModelId) {
      state = state.copyWith(
        selectedProviderId: resolved.providerId,
        clearSelectedProviderId: resolved.providerId == null,
        selectedModelId: resolved.modelId,
        clearSelectedModelId: resolved.modelId == null,
      );
    }
  }

  _ResolvedSelection _resolveSelection({
    required List<ProviderWithModels> providers,
    required String? preferredProviderId,
    required String? preferredModelId,
    String? fallbackProviderId,
    String? fallbackModelId,
  }) {
    if (providers.isEmpty) {
      return const _ResolvedSelection(providerId: null, modelId: null);
    }

    ProviderWithModels? selectedProvider;
    if (preferredProviderId != null) {
      selectedProvider = providers.firstWhereOrNull(
        (ProviderWithModels item) => item.provider.id == preferredProviderId,
      );
    }
    if (selectedProvider == null && fallbackProviderId != null) {
      selectedProvider = providers.firstWhereOrNull(
        (ProviderWithModels item) => item.provider.id == fallbackProviderId,
      );
    }
    selectedProvider ??= providers.firstWhereOrNull(
          (ProviderWithModels item) =>
              item.provider.isDefault && item.models.isNotEmpty,
        ) ??
        providers.firstWhereOrNull(
          (ProviderWithModels item) => item.models.isNotEmpty,
        ) ??
        providers.firstWhereOrNull(
          (ProviderWithModels item) => item.provider.isDefault,
        ) ??
        providers.first;

    final List<AiModel> models = selectedProvider.models;
    if (models.isEmpty) {
      return _ResolvedSelection(
        providerId: selectedProvider.provider.id,
        modelId: null,
      );
    }

    final bool hasPreferredModel = preferredModelId != null &&
        models.any((AiModel model) => model.modelId == preferredModelId);
    if (hasPreferredModel) {
      return _ResolvedSelection(
        providerId: selectedProvider.provider.id,
        modelId: preferredModelId,
      );
    }

    final bool hasFallbackModel = fallbackModelId != null &&
        models.any((AiModel model) => model.modelId == fallbackModelId);
    if (hasFallbackModel) {
      return _ResolvedSelection(
        providerId: selectedProvider.provider.id,
        modelId: fallbackModelId,
      );
    }

    return _ResolvedSelection(
      providerId: selectedProvider.provider.id,
      modelId: models.first.modelId,
    );
  }

  List<ChatMessage> _replaceMessage(
    List<ChatMessage> messages,
    ChatMessage replacement,
  ) {
    bool replaced = false;
    final List<ChatMessage> updated = messages.map((ChatMessage item) {
      if (item.id == replacement.id) {
        replaced = true;
        return replacement;
      }
      return item;
    }).toList(growable: true);

    if (!replaced) {
      updated.add(replacement);
    }
    return List<ChatMessage>.unmodifiable(updated);
  }

  String _generateChatTitle(String trimmedText) {
    if (trimmedText.isEmpty) {
      return 'Image Conversation';
    }
    final String singleLine =
        trimmedText.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (singleLine.length <= _maxGeneratedTitleLength) {
      return singleLine;
    }
    final String candidate =
        singleLine.substring(0, _maxGeneratedTitleLength).trimRight();
    final int lastSpace = candidate.lastIndexOf(' ');
    if (lastSpace >= 20) {
      return '${candidate.substring(0, lastSpace)}...';
    }
    return '$candidate...';
  }

  String? _normalizeOptionalText(String? value) {
    if (value == null) {
      return null;
    }
    final String trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _deletePendingImageFiles(
    List<PendingImageAttachment> attachments,
  ) async {
    for (final PendingImageAttachment attachment in attachments) {
      await _imageProcessor.deleteLocalImageFiles(
        localPath: attachment.processed.localPath,
        thumbnailPath: attachment.processed.thumbnailPath,
      );
    }
  }

  Future<void> _syncHistoryQuietly() async {
    try {
      await ref.read(historyControllerProvider.notifier).syncQuietly();
    } catch (_) {
      // History refresh errors must not disrupt the active chat flow.
    }
  }

  void _abortAndCleanUpActiveStream() {
    final String? streamingMessageId =
        state.isStreaming ? state.streamingMessageId : _activeStreamingMessageId;
    final String partialContent = state.isStreaming
        ? state.streamingContent
        : _activeStreamingContent;
    final bool wasFinalizing = _isFinalizingStream;

    _activeStreamingMessageId = null;
    _activeStreamingContent = '';
    _streamGeneration++;
    _cancelActiveStreamSync();

    if (streamingMessageId != null && !wasFinalizing) {
      final ChatHistoryRepository repository = _historyRepository;
      unawaited(
        _cleanupInterruptedAssistantMessage(
          repository: repository,
          assistantMessageId: streamingMessageId,
          partialContent: partialContent,
          syncHistory: true,
        ),
      );
    }
  }

  Future<void> _cleanupInterruptedAssistantMessage({
    required ChatHistoryRepository repository,
    required String assistantMessageId,
    required String partialContent,
    required bool syncHistory,
  }) async {
    try {
      if (partialContent.trim().isEmpty) {
        await repository.deleteMessage(assistantMessageId);
      } else {
        await repository.updateMessage(
          messageId: assistantMessageId,
          content: partialContent,
          finishReason: 'cancelled',
          clearErrorMessage: true,
        );
      }
      if (syncHistory) {
        await _syncHistoryQuietly();
      }
    } catch (_) {
      // Best-effort cleanup of interrupted stream placeholders.
    }
  }

  void _cancelActiveStreamSync() {
    final CancelToken? cancelToken = _activeCancelToken;
    _activeCancelToken = null;
    if (cancelToken != null && !cancelToken.isCancelled) {
      cancelToken.cancel('Chat stream cancelled.');
    }

    final StreamSubscription<AiStreamEvent>? subscription = _streamSubscription;
    _streamSubscription = null;
    if (subscription != null) {
      unawaited(subscription.cancel());
    }
    _isFinalizingStream = false;
  }

  Future<void> _disposeStreamHandles() async {
    _activeCancelToken = null;
    final StreamSubscription<AiStreamEvent>? subscription = _streamSubscription;
    _streamSubscription = null;
    if (subscription != null) {
      await subscription.cancel();
    }
  }
}

class _ResolvedSelection {
  const _ResolvedSelection({
    required this.providerId,
    required this.modelId,
  });

  final String? providerId;
  final String? modelId;
}

class _ResolvedProviderTarget {
  const _ResolvedProviderTarget({
    required this.provider,
    required this.modelId,
  });

  final AiProvider provider;
  final String modelId;
}

/// Primary Riverpod provider managing the active chat conversation state.
final NotifierProvider<ChatController, ChatState> chatControllerProvider =
    NotifierProvider<ChatController, ChatState>(ChatController.new);
