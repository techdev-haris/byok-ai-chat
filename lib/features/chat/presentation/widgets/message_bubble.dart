import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/models/models.dart';
import '../../../../core/theme/theme.dart';
import 'markdown_message_body.dart';

/// Displays a single [ChatMessage] bubble for user, assistant, or system roles,
/// supporting multimodal image attachments, live streaming indicators, inline
/// error recovery, and one-tap message copying.
class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    this.streamingContentOverride,
    this.isStreaming = false,
    this.onRetry,
    this.modelLabel,
  });

  final ChatMessage message;
  final String? streamingContentOverride;
  final bool isStreaming;
  final VoidCallback? onRetry;
  final String? modelLabel;

  @override
  Widget build(BuildContext context) {
    final String displayContent = isStreaming
        ? (streamingContentOverride ?? message.content)
        : message.content;

    return switch (message.role) {
      MessageRole.user => _UserMessageBubble(
          message: message,
          displayContent: displayContent,
        ),
      MessageRole.assistant => _AssistantMessageBubble(
          message: message,
          displayContent: displayContent,
          isStreaming: isStreaming,
          onRetry: onRetry,
          modelLabel: modelLabel,
        ),
      MessageRole.system => _SystemMessageNotice(content: displayContent),
    };
  }
}

class _UserMessageBubble extends StatelessWidget {
  const _UserMessageBubble({
    required this.message,
    required this.displayContent,
  });

  final ChatMessage message;
  final String displayContent;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final bool isDark = colorScheme.brightness == Brightness.dark;

    return LayoutBuilder(
      builder: (BuildContext layoutContext, BoxConstraints constraints) {
        final double maxWidth = constraints.maxWidth.isFinite
            ? (constraints.maxWidth * 0.84).clamp(0.0, 560.0).toDouble()
            : 560.0;

        return Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              decoration: BoxDecoration(
                color: isDark
                    ? colorScheme.primaryContainer.withAlpha(215)
                    : colorScheme.primaryContainer,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(18),
                  topRight: Radius.circular(18),
                  bottomLeft: Radius.circular(18),
                  bottomRight: Radius.circular(6),
                ),
                border: Border.all(
                  color: colorScheme.primary.withAlpha(isDark ? 90 : 45),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (message.images.isNotEmpty) ...<Widget>[
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.end,
                      children: message.images
                          .map(
                            (ChatMessageImage image) => _MessageImageThumbnail(
                              image: image,
                              isSingle: message.images.length == 1,
                            ),
                          )
                          .toList(growable: false),
                    ),
                    if (displayContent.isNotEmpty) const SizedBox(height: 10),
                  ],
                  if (displayContent.isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SelectableText(
                        displayContent,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: colorScheme.onPrimaryContainer,
                          height: 1.45,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _MessageImageThumbnail extends StatelessWidget {
  const _MessageImageThumbnail({
    required this.image,
    required this.isSingle,
  });

  final ChatMessageImage image;
  final bool isSingle;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final double width = isSingle ? 196 : 104;
    final double height = isSingle ? 148 : 104;
    final String primaryPath =
        (image.thumbnailPath != null && image.thumbnailPath!.isNotEmpty)
            ? image.thumbnailPath!
            : image.localPath;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          unawaited(_openImageViewer(context, image));
        },
        child: Container(
          width: width,
          height: height,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: colorScheme.onPrimaryContainer.withAlpha(45),
            ),
          ),
          child: Image.file(
            File(primaryPath),
            fit: BoxFit.cover,
            errorBuilder: (
              BuildContext primaryContext,
              Object error,
              StackTrace? stackTrace,
            ) {
              if (primaryPath != image.localPath &&
                  image.localPath.isNotEmpty) {
                return Image.file(
                  File(image.localPath),
                  fit: BoxFit.cover,
                  errorBuilder: (
                    BuildContext fallbackContext,
                    Object fallbackError,
                    StackTrace? fallbackStack,
                  ) {
                    return _MissingImagePlaceholder(colorScheme: colorScheme);
                  },
                );
              }
              return _MissingImagePlaceholder(colorScheme: colorScheme);
            },
          ),
        ),
      ),
    );
  }

  Future<void> _openImageViewer(
    BuildContext context,
    ChatMessageImage image,
  ) async {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withAlpha(220),
      builder: (BuildContext dialogContext) {
        final ThemeData theme = Theme.of(dialogContext);
        final ColorScheme colorScheme = theme.colorScheme;
        final bool hasDimensions = image.width != null &&
            image.height != null &&
            image.width! > 0 &&
            image.height! > 0;

        return Dialog.fullscreen(
          backgroundColor: Colors.transparent,
          child: Stack(
            children: <Widget>[
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(dialogContext).pop<void>(),
                  child: Center(
                    child: GestureDetector(
                      onTap: () {},
                      child: InteractiveViewer(
                        minScale: 0.75,
                        maxScale: 4.0,
                        child: Image.file(
                          File(image.localPath),
                          fit: BoxFit.contain,
                          errorBuilder: (
                            BuildContext errorContext,
                            Object error,
                            StackTrace? stackTrace,
                          ) {
                            return Container(
                              padding: const EdgeInsets.all(24),
                              decoration: BoxDecoration(
                                color: colorScheme.surfaceContainerLow,
                                borderRadius: BorderRadius.circular(
                                  AppTheme.radiusLarge,
                                ),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Icon(
                                    Icons.broken_image_outlined,
                                    size: 44,
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    'Image file is no longer available on disk.',
                                    style: theme.textTheme.bodyMedium,
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      children: <Widget>[
                        if (hasDimensions)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withAlpha(140),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${image.width} × ${image.height}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: Colors.white,
                              ),
                            ),
                          ),
                        const Spacer(),
                        IconButton.filled(
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.black.withAlpha(150),
                            foregroundColor: Colors.white,
                          ),
                          tooltip: 'Close image preview',
                          onPressed: () =>
                              Navigator.of(dialogContext).pop<void>(),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MissingImagePlaceholder extends StatelessWidget {
  const _MissingImagePlaceholder({required this.colorScheme});

  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: colorScheme.surfaceContainerHigh,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.broken_image_outlined,
                size: 26,
                color: colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 4),
              Text(
                'Image unavailable',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AssistantMessageBubble extends StatelessWidget {
  const _AssistantMessageBubble({
    required this.message,
    required this.displayContent,
    required this.isStreaming,
    required this.onRetry,
    required this.modelLabel,
  });

  final ChatMessage message;
  final String displayContent;
  final bool isStreaming;
  final VoidCallback? onRetry;
  final String? modelLabel;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final bool isDark = colorScheme.brightness == Brightness.dark;
    final bool hasError = !isStreaming &&
        message.errorMessage != null &&
        message.errorMessage!.trim().isNotEmpty;
    final bool isCancelled =
        !isStreaming && message.finishReason == 'cancelled';
    final bool hasTokens =
        !isStreaming && message.tokensUsed != null && message.tokensUsed! > 0;
    final bool showFooter =
        !isStreaming && (displayContent.isNotEmpty || isCancelled || hasTokens);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark
            ? colorScheme.surfaceContainerLow
            : colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
        border: Border.all(
          color: hasError
              ? colorScheme.error.withAlpha(110)
              : colorScheme.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  Icons.auto_awesome_rounded,
                  size: 16,
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  (modelLabel != null && modelLabel!.trim().isNotEmpty)
                      ? modelLabel!.trim()
                      : 'Assistant',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colorScheme.onSurface,
                  ),
                ),
              ),
              if (isStreaming) const _StreamingStatusPill(),
            ],
          ),
          const SizedBox(height: 10),
          if (isStreaming && displayContent.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: _AnimatedTypingIndicator(),
            )
          else if (displayContent.isNotEmpty) ...<Widget>[
            MarkdownMessageBody(
              content: displayContent,
              isStreaming: isStreaming,
            ),
            if (isStreaming) ...<Widget>[
              const SizedBox(height: 8),
              const _StreamingCursorPill(),
            ],
          ],
          if (hasError) ...<Widget>[
            if (displayContent.isNotEmpty) const SizedBox(height: 12),
            _InlineErrorCard(
              message: message.errorMessage!.trim(),
              onRetry: onRetry,
            ),
          ],
          if (showFooter) ...<Widget>[
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      if (isCancelled)
                        _FooterBadge(
                          icon: Icons.stop_circle_outlined,
                          label: 'Stopped',
                          backgroundColor: colorScheme.secondaryContainer,
                          foregroundColor: colorScheme.onSecondaryContainer,
                        ),
                      if (hasTokens)
                        _FooterBadge(
                          icon: Icons.data_usage_outlined,
                          label: _formatTokens(message.tokensUsed!),
                          backgroundColor: colorScheme.surfaceContainer,
                          foregroundColor: colorScheme.onSurfaceVariant,
                        ),
                    ],
                  ),
                ),
                if (displayContent.isNotEmpty)
                  _CopyMessageButton(content: displayContent),
              ],
            ),
          ],
        ],
      ),
    );
  }

  String _formatTokens(int tokens) {
    if (tokens >= 1000) {
      final double thousands = tokens / 1000;
      final String formatted =
          thousands.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '');
      return '${formatted}K tokens';
    }
    return '$tokens tokens';
  }
}

class _InlineErrorCard extends StatelessWidget {
  const _InlineErrorCard({
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        border: Border.all(color: colorScheme.error.withAlpha(90)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                Icons.error_outline_rounded,
                size: 18,
                color: colorScheme.error,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ],
          ),
          if (onRetry != null) ...<Widget>[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                onPressed: onRetry,
                style: FilledButton.styleFrom(
                  backgroundColor: colorScheme.error.withAlpha(32),
                  foregroundColor: colorScheme.onErrorContainer,
                  minimumSize: const Size(44, 36),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Retry'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _FooterBadge extends StatelessWidget {
  const _FooterBadge({
    required this.icon,
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final IconData icon;
  final String label;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 12, color: foregroundColor),
          const SizedBox(width: 4),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: foregroundColor,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ],
      ),
    );
  }
}

class _CopyMessageButton extends StatefulWidget {
  const _CopyMessageButton({required this.content});

  final String content;

  @override
  State<_CopyMessageButton> createState() => _CopyMessageButtonState();
}

class _CopyMessageButtonState extends State<_CopyMessageButton> {
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _copyMessage() async {
    await Clipboard.setData(ClipboardData(text: widget.content));
    if (!mounted) {
      return;
    }
    _resetTimer?.cancel();
    setState(() {
      _copied = true;
    });
    _resetTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted) {
        return;
      }
      setState(() {
        _copied = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;

    return IconButton(
      onPressed: () {
        unawaited(_copyMessage());
      },
      tooltip: _copied ? 'Copied' : 'Copy message',
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
      icon: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        child: _copied
            ? Icon(
                Icons.check_rounded,
                key: const ValueKey<String>('check'),
                size: 18,
                color: colorScheme.primary,
              )
            : Icon(
                Icons.content_copy_rounded,
                key: const ValueKey<String>('copy'),
                size: 18,
                color: colorScheme.onSurfaceVariant,
              ),
      ),
    );
  }
}

class _StreamingStatusPill extends StatelessWidget {
  const _StreamingStatusPill();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            width: 10,
            height: 10,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: colorScheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            'Streaming',
            style: theme.textTheme.labelSmall?.copyWith(
              color: colorScheme.onPrimaryContainer,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _StreamingCursorPill extends StatefulWidget {
  const _StreamingCursorPill();

  @override
  State<_StreamingCursorPill> createState() => _StreamingCursorPillState();
}

class _StreamingCursorPillState extends State<_StreamingCursorPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _curvedAnimation;
  late final Animation<double> _opacityAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    _curvedAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOut,
    );
    _opacityAnimation = Tween<double>(
      begin: 0.25,
      end: 1.0,
    ).animate(_curvedAnimation);
    unawaited(_controller.repeat(reverse: true));
  }

  @override
  void dispose() {
    _curvedAnimation.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;

    return FadeTransition(
      opacity: _opacityAnimation,
      child: Container(
        width: 14,
        height: 6,
        decoration: BoxDecoration(
          color: colorScheme.primary,
          borderRadius: BorderRadius.circular(999),
        ),
      ),
    );
  }
}

class _AnimatedTypingIndicator extends StatefulWidget {
  const _AnimatedTypingIndicator();

  @override
  State<_AnimatedTypingIndicator> createState() =>
      _AnimatedTypingIndicatorState();
}

class _AnimatedTypingIndicatorState extends State<_AnimatedTypingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final List<CurvedAnimation> _dotAnimations;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    _dotAnimations = List<CurvedAnimation>.generate(
      3,
      (int index) {
        final double start = index * 0.2;
        final double end = (start + 0.6).clamp(0.0, 1.0).toDouble();
        return CurvedAnimation(
          parent: _controller,
          curve: Interval(start, end, curve: Curves.easeInOut),
        );
      },
      growable: false,
    );
    unawaited(_controller.repeat());
  }

  @override
  void dispose() {
    for (final CurvedAnimation animation in _dotAnimations) {
      animation.dispose();
    }
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List<Widget>.generate(_dotAnimations.length, (int index) {
        final CurvedAnimation animation = _dotAnimations[index];

        return AnimatedBuilder(
          animation: animation,
          builder: (BuildContext dotContext, Widget? child) {
            final double t = animation.value;
            final double pulse = t <= 0.5 ? t * 2 : (1 - t) * 2;
            final int alpha =
                (90 + (pulse * 165)).round().clamp(90, 255).toInt();
            final double scale = 0.8 + (pulse * 0.35);

            return Padding(
              padding: EdgeInsets.only(right: index == 2 ? 0 : 6),
              child: Transform.scale(
                scale: scale,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: colorScheme.primary.withAlpha(alpha),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            );
          },
        );
      }),
    );
  }
}

class _SystemMessageNotice extends StatelessWidget {
  const _SystemMessageNotice({required this.content});

  final String content;

  @override
  Widget build(BuildContext context) {
    if (content.trim().isEmpty) {
      return const SizedBox.shrink();
    }
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;

    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 460),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colorScheme.outlineVariant),
        ),
        child: Text(
          content.trim(),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
