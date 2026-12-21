import 'dart:async';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/models.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/theme.dart';
import '../../history/history.dart';
import '../../providers/providers.dart';
import '../../proxy/proxy.dart';
import '../domain/chat_controller.dart';
import '../domain/chat_state.dart';
import 'widgets/chat_input_bar.dart';
import 'widgets/chat_settings_sheet.dart';
import 'widgets/message_bubble.dart';
import 'widgets/provider_model_switcher.dart';

/// Main multimodal BYOK AI chat workspace integrating provider/model switching,
/// local chat history drawer, per-chat settings, smart auto-scrolling message
/// streaming, and multimodal text/image/voice input.
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key});

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  static const double _autoScrollThresholdPx = 110;
  static const double _jumpToLatestThresholdPx = 220;

  static const List<_StarterPrompt> _starterPrompts = <_StarterPrompt>[
    _StarterPrompt(
      icon: Icons.code_rounded,
      label: 'Explain this code snippet',
      prompt:
          'Explain how this code snippet works step by step and highlight any potential edge cases:',
    ),
    _StarterPrompt(
      icon: Icons.image_search_outlined,
      label: 'Summarize a photo',
      prompt:
          'I want to share a photo with you. What details can you extract, summarize, or transcribe from images?',
    ),
    _StarterPrompt(
      icon: Icons.architecture_outlined,
      label: 'Brainstorm architecture ideas',
      prompt:
          'Help me brainstorm a clean, scalable architecture with trade-offs for a cross-platform mobile app.',
    ),
    _StarterPrompt(
      icon: Icons.mail_outline_rounded,
      label: 'Draft a concise email',
      prompt:
          'Draft a clear, concise, and professional follow-up email summarizing project milestones and next steps.',
    ),
  ];

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final ScrollController _scrollController = ScrollController();

  bool _isNearBottom = true;
  bool _showJumpToLatest = false;
  bool _isAutoScrollScheduled = false;
  bool _pendingAnimatedScroll = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleScrollChanged);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_handleScrollChanged);
    _scrollController.dispose();
    super.dispose();
  }

  void _handleScrollChanged() {
    if (!_scrollController.hasClients) {
      return;
    }
    final ScrollPosition position = _scrollController.position;
    final double distanceFromBottom =
        (position.maxScrollExtent - position.pixels).clamp(0.0, double.infinity);

    final bool nearBottom = distanceFromBottom <= _autoScrollThresholdPx;
    final bool shouldShowJump = distanceFromBottom > _jumpToLatestThresholdPx;

    _isNearBottom = nearBottom;
    if (shouldShowJump != _showJumpToLatest) {
      setState(() {
        _showJumpToLatest = shouldShowJump;
      });
    }
  }

  void _scheduleScrollToBottom({
    bool force = false,
    bool animated = true,
  }) {
    if (!force && !_isNearBottom) {
      return;
    }
    if (animated) {
      _pendingAnimatedScroll = true;
    }
    if (_isAutoScrollScheduled) {
      return;
    }
    _isAutoScrollScheduled = true;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _isAutoScrollScheduled = false;
      final bool shouldAnimate = _pendingAnimatedScroll;
      _pendingAnimatedScroll = false;

      if (!mounted || !_scrollController.hasClients) {
        return;
      }
      final double target = _scrollController.position.maxScrollExtent;
      if (shouldAnimate) {
        unawaited(
          _scrollController.animateTo(
            target,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          ),
        );
      } else {
        _scrollController.jumpTo(target);
      }
    });
  }

  void _jumpToLatest() {
    _isNearBottom = true;
    if (_showJumpToLatest) {
      setState(() {
        _showJumpToLatest = false;
      });
    }
    _scheduleScrollToBottom(force: true, animated: true);
  }

  void _closeDrawerIfOpen() {
    final ScaffoldState? scaffoldState = _scaffoldKey.currentState;
    if (scaffoldState != null && scaffoldState.isDrawerOpen) {
      Navigator.of(context).pop();
    }
  }

  void _handleStartNewChat() {
    _closeDrawerIfOpen();
    _isNearBottom = true;
    if (_showJumpToLatest) {
      setState(() {
        _showJumpToLatest = false;
      });
    }
    ref.read(chatControllerProvider.notifier).startNewChat();
  }

  void _handleSelectChat(String chatId) {
    _closeDrawerIfOpen();
    _isNearBottom = true;
    if (_showJumpToLatest) {
      setState(() {
        _showJumpToLatest = false;
      });
    }
    unawaited(ref.read(chatControllerProvider.notifier).loadChat(chatId));
  }

  void _handleChatDeleted(String chatId) {
    unawaited(
      ref.read(chatControllerProvider.notifier).handleChatDeleted(chatId),
    );
  }

  void _openProviders() {
    _closeDrawerIfOpen();
    unawaited(context.push(AppRoutes.providers));
  }

  void _openGetFreeKey() {
    _closeDrawerIfOpen();
    unawaited(context.push(AppRoutes.getFreeApiKey));
  }

  void _openSettings() {
    _closeDrawerIfOpen();
    unawaited(context.push(AppRoutes.settings));
  }

  void _openLocalProxy() {
    _closeDrawerIfOpen();
    unawaited(context.push(AppRoutes.localProxy));
  }

  Future<void> _openChatSettings(ChatState chatState) async {
    final ChatSettingsResult? result = await ChatSettingsSheet.show(
      context,
      initialSystemPrompt: chatState.effectiveSystemPrompt,
      initialTemperature: chatState.effectiveTemperature,
    );

    if (!mounted || result == null) {
      return;
    }

    await ref.read(chatControllerProvider.notifier).updateChatSettings(
          systemPrompt: result.systemPrompt,
          clearSystemPrompt: result.systemPrompt == null,
          temperature: result.temperature,
        );
  }

  bool _hasCustomChatSettings(ChatState chatState) {
    final bool hasCustomPrompt = chatState.effectiveSystemPrompt != null &&
        chatState.effectiveSystemPrompt!.trim().isNotEmpty;
    final bool hasNonDefaultTemperature =
        (chatState.effectiveTemperature - ChatSettingsSheet.defaultTemperature)
                .abs() >
            0.05;
    return hasCustomPrompt || hasNonDefaultTemperature;
  }

  void _showErrorSnackBar(String message) {
    if (!mounted) {
      return;
    }
    final ScaffoldMessengerState? messenger =
        ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: SnackBarAction(
            label: 'Dismiss',
            onPressed: () {
              ref.read(chatControllerProvider.notifier).clearError();
            },
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<ChatState>(
      chatControllerProvider,
      (ChatState? previous, ChatState next) {
        final String? nextError = next.errorMessage;
        if (nextError != null &&
            nextError.trim().isNotEmpty &&
            nextError != previous?.errorMessage) {
          _showErrorSnackBar(nextError.trim());
        }

        final bool sessionChanged =
            previous?.activeSession?.id != next.activeSession?.id;
        final bool finishedLoadingSession =
            (previous?.isLoadingSession ?? false) && !next.isLoadingSession;
        final bool messagesAdded =
            next.messages.length > (previous?.messages.length ?? 0);
        final bool streamProgressed = next.isStreaming &&
            next.streamingContent.length !=
                (previous?.streamingContent.length ?? 0);

        if (next.messages.isEmpty) {
          _isNearBottom = true;
          if (_showJumpToLatest) {
            setState(() {
              _showJumpToLatest = false;
            });
          }
          return;
        }

        if (sessionChanged || finishedLoadingSession) {
          _isNearBottom = true;
          if (_showJumpToLatest) {
            setState(() {
              _showJumpToLatest = false;
            });
          }
          _scheduleScrollToBottom(force: true, animated: false);
          return;
        }

        if (messagesAdded) {
          final ChatMessage lastMessage = next.messages.last;
          final bool forceScroll = lastMessage.role == MessageRole.user;
          if (forceScroll) {
            _isNearBottom = true;
          }
          _scheduleScrollToBottom(force: forceScroll, animated: true);
          return;
        }

        if (streamProgressed) {
          _scheduleScrollToBottom(force: false, animated: false);
        }
      },
    );

    final ChatState chatState = ref.watch(chatControllerProvider);
    final bool isProxyRunning = ref.watch(
      localProxyControllerProvider.select(
        (LocalProxyState s) => s.isRunning,
      ),
    );
    final AsyncValue<List<ProviderWithModels>> providersAsync =
        ref.watch(providersControllerProvider);
    final List<ProviderWithModels> providers =
        providersAsync.valueOrNull ?? const <ProviderWithModels>[];
    final bool isLoadingProviders =
        providersAsync.isLoading && providersAsync.valueOrNull == null;
    final bool hasProviders = providers.isNotEmpty;

    final ProviderWithModels? activeProvider =
        chatState.selectedProviderId == null
            ? null
            : providers.firstWhereOrNull(
                (ProviderWithModels entry) =>
                    entry.provider.id == chatState.selectedProviderId,
              );
    final AiModel? activeModel =
        (activeProvider == null || chatState.selectedModelId == null)
            ? null
            : activeProvider.models.firstWhereOrNull(
                (AiModel model) => model.modelId == chatState.selectedModelId,
              );

    final String? activeModelLabel =
        activeModel?.displayName ?? chatState.selectedModelId;
    final bool hasCustomSettings = _hasCustomChatSettings(chatState);
    final bool canStartNewChat = chatState.hasMessages ||
        chatState.activeSession != null ||
        chatState.pendingImages.isNotEmpty ||
        chatState.isStreaming;

    return Scaffold(
      key: _scaffoldKey,
      drawer: ChatHistoryDrawer(
        activeChatId: chatState.activeSession?.id,
        onNewChat: _handleStartNewChat,
        onSelectChat: _handleSelectChat,
        onChatDeleted: _handleChatDeleted,
        onOpenProviders: _openProviders,
        onOpenProxy: _openLocalProxy,
        isProxyRunning: isProxyRunning,
        onOpenSettings: _openSettings,
        onOpenGetFreeKey: _openGetFreeKey,
      ),
      appBar: AppBar(
        titleSpacing: 4,
        title: ProviderModelSwitcher(
          selectedProviderId: chatState.selectedProviderId,
          selectedModelId: chatState.selectedModelId,
          enabled: !chatState.isStreaming,
          onSelectModel: (String providerId, String modelId) {
            unawaited(
              ref
                  .read(chatControllerProvider.notifier)
                  .selectProviderAndModel(
                    providerId: providerId,
                    modelId: modelId,
                  ),
            );
          },
          onManageProviders: _openProviders,
        ),
        actions: <Widget>[
          IconButton(
            onPressed: _openLocalProxy,
            tooltip: isProxyRunning
                ? 'Local AI Proxy (Running)'
                : 'Local AI Proxy & agy-byom',
            icon: _ProxyIconWithStatus(isRunning: isProxyRunning),
          ),
          IconButton(
            onPressed: chatState.isStreaming
                ? null
                : () {
                    unawaited(_openChatSettings(chatState));
                  },
            tooltip: 'Chat settings',
            icon: _SettingsIconWithBadge(
              showBadge: hasCustomSettings,
            ),
          ),
          IconButton(
            onPressed: canStartNewChat ? _handleStartNewChat : null,
            tooltip: 'New chat',
            icon: const Icon(Icons.add_comment_outlined),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (chatState.errorMessage != null &&
              chatState.errorMessage!.trim().isNotEmpty)
            _InlineErrorBanner(
              message: chatState.errorMessage!.trim(),
              onDismiss: () {
                ref.read(chatControllerProvider.notifier).clearError();
              },
            ),
          Expanded(
            child: Stack(
              children: <Widget>[
                _buildConversationBody(
                  context: context,
                  chatState: chatState,
                  isLoadingProviders: isLoadingProviders,
                  hasProviders: hasProviders,
                  activeProvider: activeProvider,
                  activeModel: activeModel,
                  activeModelLabel: activeModelLabel,
                  hasCustomSettings: hasCustomSettings,
                ),
                Positioned(
                  right: 16,
                  bottom: 14,
                  child: AnimatedSlide(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    offset:
                        _showJumpToLatest ? Offset.zero : const Offset(0, 1.4),
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 160),
                      opacity: _showJumpToLatest ? 1.0 : 0.0,
                      child: IgnorePointer(
                        ignoring: !_showJumpToLatest,
                        child: FloatingActionButton.small(
                          heroTag: 'chat_jump_to_latest_fab',
                          tooltip: 'Jump to latest',
                          onPressed: _jumpToLatest,
                          child: const Icon(Icons.arrow_downward_rounded),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          ChatInputBar(
            pendingImages: chatState.pendingImages,
            isProcessingImages: chatState.isProcessingImages,
            isStreaming: chatState.isStreaming,
            enabled: !chatState.isLoadingSession,
            hintText: !hasProviders && !isLoadingProviders
                ? 'Configure an AI provider to start chatting...'
                : activeModelLabel != null
                    ? 'Message $activeModelLabel...'
                    : 'Message AI...',
            onImagePicked: (File file) =>
                ref.read(chatControllerProvider.notifier).addImageFile(file),
            onRemoveImage: (String attachmentId) {
              unawaited(
                ref
                    .read(chatControllerProvider.notifier)
                    .removePendingImage(attachmentId),
              );
            },
            onSend: (String text) =>
                ref.read(chatControllerProvider.notifier).sendMessage(text),
            onStopGenerating: () {
              unawaited(
                ref.read(chatControllerProvider.notifier).stopGenerating(),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildConversationBody({
    required BuildContext context,
    required ChatState chatState,
    required bool isLoadingProviders,
    required bool hasProviders,
    required ProviderWithModels? activeProvider,
    required AiModel? activeModel,
    required String? activeModelLabel,
    required bool hasCustomSettings,
  }) {
    if (chatState.isLoadingSession) {
      return const Center(
        child: CircularProgressIndicator(),
      );
    }

    if (!chatState.hasMessages) {
      if (isLoadingProviders) {
        return const Center(
          child: CircularProgressIndicator(),
        );
      }

      if (!hasProviders) {
        return _NoProviderWelcomeView(
          onConfigureProvider: _openProviders,
          onOpenGetFreeKey: _openGetFreeKey,
        );
      }

      return _EmptyConversationView(
        providerName: activeProvider?.provider.name,
        modelName: activeModel?.displayName ?? chatState.selectedModelId,
        supportsVision: activeModel?.supportsVision ?? false,
        systemPrompt: chatState.effectiveSystemPrompt,
        temperature: chatState.effectiveTemperature,
        hasCustomSettings: hasCustomSettings,
        starterPrompts: _starterPrompts,
        hasModelsForProvider: activeProvider != null &&
            activeProvider.models.isNotEmpty &&
            chatState.selectedModelId != null,
        onTapSettings: () {
          unawaited(_openChatSettings(chatState));
        },
        onManageProviders: _openProviders,
        onSelectStarterPrompt: (_StarterPrompt starter) {
          unawaited(
            ref
                .read(chatControllerProvider.notifier)
                .sendMessage(starter.prompt),
          );
        },
      );
    }

    final List<ChatMessage> messages = chatState.messages;
    final int lastMessageIndex = messages.length - 1;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => FocusScope.of(context).unfocus(),
      child: ListView.builder(
        controller: _scrollController,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        itemCount: messages.length,
        itemBuilder: (BuildContext listContext, int index) {
          final ChatMessage message = messages[index];
          final bool isActiveStreamingMessage = chatState.isStreaming &&
              chatState.streamingMessageId == message.id;
          final bool isRetryableFailedMessage = !chatState.isStreaming &&
              index == lastMessageIndex &&
              message.role == MessageRole.assistant &&
              message.errorMessage != null &&
              message.errorMessage!.trim().isNotEmpty;

          return Padding(
            padding: EdgeInsets.only(
              bottom: index == lastMessageIndex ? 0 : 12,
            ),
            child: MessageBubble(
              key: ValueKey<String>(message.id),
              message: message,
              isStreaming: isActiveStreamingMessage,
              streamingContentOverride:
                  isActiveStreamingMessage ? chatState.streamingContent : null,
              modelLabel: message.role == MessageRole.assistant
                  ? activeModelLabel
                  : null,
              onRetry: isRetryableFailedMessage
                  ? () {
                      unawaited(
                        ref
                            .read(chatControllerProvider.notifier)
                            .retryLastMessage(),
                      );
                    }
                  : null,
            ),
          );
        },
      ),
    );
  }
}

class _ProxyIconWithStatus extends StatelessWidget {
  const _ProxyIconWithStatus({required this.isRunning});

  final bool isRunning;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;

    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        Icon(
          Icons.router_outlined,
          color: isRunning ? colorScheme.primary : null,
        ),
        if (isRunning)
          Positioned(
            top: -1,
            right: -1,
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: Colors.green,
                shape: BoxShape.circle,
                border: Border.all(
                  color: colorScheme.surface,
                  width: 1.5,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _SettingsIconWithBadge extends StatelessWidget {
  const _SettingsIconWithBadge({required this.showBadge});

  final bool showBadge;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;

    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        const Icon(Icons.tune_outlined),
        if (showBadge)
          Positioned(
            top: -1,
            right: -1,
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: colorScheme.primary,
                shape: BoxShape.circle,
                border: Border.all(
                  color: colorScheme.surface,
                  width: 1.5,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _InlineErrorBanner extends StatelessWidget {
  const _InlineErrorBanner({
    required this.message,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        border: Border(
          bottom: BorderSide(color: colorScheme.error.withAlpha(80)),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.error_outline_rounded,
            size: 18,
            color: colorScheme.error,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onErrorContainer,
              ),
            ),
          ),
          IconButton(
            onPressed: onDismiss,
            tooltip: 'Dismiss error',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            icon: Icon(
              Icons.close_rounded,
              size: 18,
              color: colorScheme.onErrorContainer,
            ),
          ),
        ],
      ),
    );
  }
}

class _NoProviderWelcomeView extends StatelessWidget {
  const _NoProviderWelcomeView({
    required this.onConfigureProvider,
    required this.onOpenGetFreeKey,
  });

  final VoidCallback onConfigureProvider;
  final VoidCallback onOpenGetFreeKey;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final bool isDark = colorScheme.brightness == Brightness.dark;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: isDark
                  ? colorScheme.surfaceContainerLow
                  : colorScheme.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
              border: Border.all(color: colorScheme.outlineVariant),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Icon(
                    Icons.key_outlined,
                    size: 30,
                    color: colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'Welcome to BYOK AI Chat',
                  style: theme.textTheme.headlineSmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  'Connect OpenAI, Gemini, Anthropic, OpenRouter, or any local OpenAI-compatible gateway using your own API key. Keys stay encrypted on this device.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: <Widget>[
                    _FeatureCapabilityChip(
                      icon: Icons.bolt_outlined,
                      label: 'Live Streaming',
                      colorScheme: colorScheme,
                    ),
                    _FeatureCapabilityChip(
                      icon: Icons.visibility_outlined,
                      label: 'Vision',
                      colorScheme: colorScheme,
                    ),
                    _FeatureCapabilityChip(
                      icon: Icons.mic_none_outlined,
                      label: 'Voice Input',
                      colorScheme: colorScheme,
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: onConfigureProvider,
                    icon: const Icon(Icons.hub_outlined),
                    label: const Text('Configure AI Provider'),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: onOpenGetFreeKey,
                    icon: const Icon(Icons.vpn_key_outlined),
                    label: const Text('Get a free API key'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyConversationView extends StatelessWidget {
  const _EmptyConversationView({
    required this.providerName,
    required this.modelName,
    required this.supportsVision,
    required this.systemPrompt,
    required this.temperature,
    required this.hasCustomSettings,
    required this.starterPrompts,
    required this.hasModelsForProvider,
    required this.onTapSettings,
    required this.onManageProviders,
    required this.onSelectStarterPrompt,
  });

  final String? providerName;
  final String? modelName;
  final bool supportsVision;
  final String? systemPrompt;
  final double temperature;
  final bool hasCustomSettings;
  final List<_StarterPrompt> starterPrompts;
  final bool hasModelsForProvider;
  final VoidCallback onTapSettings;
  final VoidCallback onManageProviders;
  final ValueChanged<_StarterPrompt> onSelectStarterPrompt;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final bool isDark = colorScheme.brightness == Brightness.dark;
    final String? trimmedPrompt = systemPrompt?.trim();
    final bool hasPrompt = trimmedPrompt != null && trimmedPrompt.isNotEmpty;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Icon(
                  Icons.auto_awesome_rounded,
                  size: 28,
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'How can I help today?',
                style: theme.textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              if (modelName != null && modelName!.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: isDark
                        ? colorScheme.surfaceContainerLow
                        : colorScheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: colorScheme.outlineVariant),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        Icons.memory_outlined,
                        size: 14,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          providerName != null
                              ? '$providerName · $modelName'
                              : modelName!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colorScheme.onSurface,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (supportsVision) ...<Widget>[
                        const SizedBox(width: 6),
                        Icon(
                          Icons.visibility_outlined,
                          size: 14,
                          color: colorScheme.secondary,
                        ),
                      ],
                    ],
                  ),
                ),
              if (hasCustomSettings) ...<Widget>[
                const SizedBox(height: 10),
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: onTapSettings,
                  child: Ink(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.secondaryContainer.withAlpha(170),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.tune_outlined,
                          size: 14,
                          color: colorScheme.onSecondaryContainer,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            hasPrompt
                                ? 'Custom prompt · Temp ${temperature.toStringAsFixed(1)}'
                                : 'Temperature ${temperature.toStringAsFixed(1)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSecondaryContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Text(
                'Type a prompt, attach photos for multimodal analysis, or tap the microphone to dictate.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              if (!hasModelsForProvider) ...<Widget>[
                const SizedBox(height: 18),
                OutlinedButton.icon(
                  onPressed: onManageProviders,
                  icon: const Icon(Icons.cloud_download_outlined, size: 18),
                  label: const Text('Fetch or Add Models'),
                ),
              ] else ...<Widget>[
                const SizedBox(height: 22),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: starterPrompts.map((_StarterPrompt starter) {
                    return ActionChip(
                      avatar: Icon(
                        starter.icon,
                        size: 16,
                        color: colorScheme.primary,
                      ),
                      label: Text(starter.label),
                      onPressed: () => onSelectStarterPrompt(starter),
                    );
                  }).toList(growable: false),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FeatureCapabilityChip extends StatelessWidget {
  const _FeatureCapabilityChip({
    required this.icon,
    required this.label,
    required this.colorScheme,
  });

  final IconData icon;
  final String label;
  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 14, color: colorScheme.primary),
          const SizedBox(width: 5),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ],
      ),
    );
  }
}

class _StarterPrompt {
  const _StarterPrompt({
    required this.icon,
    required this.label,
    required this.prompt,
  });

  final IconData icon;
  final String label;
  final String prompt;
}
