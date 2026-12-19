import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../data/voice_input_service.dart';
import '../../domain/chat_state.dart';

/// Multimodal chat composer featuring staged image thumbnails, camera/gallery
/// picker sheet, live speech-to-text dictation, auto-expanding text input, and
/// a contextual Send / Stop Generating button.
class ChatInputBar extends ConsumerStatefulWidget {
  const ChatInputBar({
    super.key,
    required this.pendingImages,
    required this.isProcessingImages,
    required this.isStreaming,
    required this.onSend,
    required this.onStopGenerating,
    required this.onImagePicked,
    required this.onRemoveImage,
    this.maxImages = 4,
    this.enabled = true,
    this.hintText = 'Message AI...',
    this.imagePicker,
  });

  final List<PendingImageAttachment> pendingImages;
  final bool isProcessingImages;
  final bool isStreaming;
  final Future<bool> Function(String text) onSend;
  final VoidCallback onStopGenerating;
  final Future<void> Function(File file) onImagePicked;
  final ValueChanged<String> onRemoveImage;
  final int maxImages;
  final bool enabled;
  final String hintText;
  final ImagePicker? imagePicker;

  @override
  ConsumerState<ChatInputBar> createState() => _ChatInputBarState();
}

class _ChatInputBarState extends ConsumerState<ChatInputBar>
    with SingleTickerProviderStateMixin {
  final TextEditingController _textController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  late final ImagePicker _imagePicker = widget.imagePicker ?? ImagePicker();
  late final VoiceInputService _voiceService;
  late final AnimationController _micPulseController;

  bool _hasText = false;
  bool _isListening = false;
  bool _isStartingVoice = false;
  bool _isPickingImage = false;
  bool _isSending = false;
  String _dictationPrefix = '';

  @override
  void initState() {
    super.initState();
    _voiceService = ref.read(voiceInputServiceProvider);
    _micPulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _textController.addListener(_handleTextChanged);
  }

  @override
  void didUpdateWidget(covariant ChatInputBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isStreaming && widget.isStreaming && _isListening) {
      _stopListeningUi();
      unawaited(_voiceService.stopListening());
    }
  }

  @override
  void dispose() {
    _textController.removeListener(_handleTextChanged);
    if (_isListening) {
      unawaited(_voiceService.cancelListening());
    }
    _micPulseController.dispose();
    _focusNode.dispose();
    _textController.dispose();
    super.dispose();
  }

  void _handleTextChanged() {
    final bool nextHasText = _textController.text.trim().isNotEmpty;
    if (nextHasText != _hasText) {
      setState(() {
        _hasText = nextHasText;
      });
    }
  }

  bool get _canSend =>
      widget.enabled &&
      !widget.isStreaming &&
      !widget.isProcessingImages &&
      !_isSending &&
      (_hasText || widget.pendingImages.isNotEmpty);

  Future<void> _handleSend() async {
    if (!_canSend) {
      return;
    }

    if (_isListening) {
      _stopListeningUi();
      unawaited(_voiceService.stopListening());
    }

    final String text = _textController.text.trim();
    setState(() {
      _isSending = true;
    });

    try {
      final bool accepted = await widget.onSend(text);
      if (mounted && accepted) {
        _textController.clear();
        _dictationPrefix = '';
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSending = false;
        });
      }
    }
  }

  Future<void> _openImageSourceSheet() async {
    if (!widget.enabled ||
        widget.isStreaming ||
        widget.isProcessingImages ||
        _isPickingImage) {
      return;
    }

    if (widget.pendingImages.length >= widget.maxImages) {
      _showSnackBar(
        'You can attach up to ${widget.maxImages} images per message.',
      );
      return;
    }

    _focusNode.unfocus();

    final ImageSource? selectedSource =
        await showModalBottomSheet<ImageSource>(
      context: context,
      useSafeArea: true,
      builder: (BuildContext sheetContext) {
        final ThemeData theme = Theme.of(sheetContext);
        final ColorScheme colorScheme = theme.colorScheme;

        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Text(
                    'Attach Image',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                const SizedBox(height: 8),
                ListTile(
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.photo_camera_outlined,
                      color: colorScheme.onPrimaryContainer,
                    ),
                  ),
                  title: const Text('Take Photo'),
                  subtitle: const Text('Capture a new photo with your camera'),
                  onTap: () => Navigator.of(sheetContext).pop<ImageSource>(
                    ImageSource.camera,
                  ),
                ),
                const SizedBox(height: 4),
                ListTile(
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.photo_library_outlined,
                      color: colorScheme.onSecondaryContainer,
                    ),
                  ),
                  title: const Text('Choose from Gallery'),
                  subtitle: const Text('Select an existing image from device'),
                  onTap: () => Navigator.of(sheetContext).pop<ImageSource>(
                    ImageSource.gallery,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (!mounted || selectedSource == null) {
      return;
    }

    await _pickImage(selectedSource);
  }

  Future<void> _pickImage(ImageSource source) async {
    setState(() {
      _isPickingImage = true;
    });

    try {
      final XFile? pickedFile = await _imagePicker.pickImage(source: source);
      if (!mounted || pickedFile == null) {
        return;
      }
      await widget.onImagePicked(File(pickedFile.path));
    } on PlatformException catch (error) {
      if (!mounted) {
        return;
      }
      final String code = error.code.toLowerCase();
      final bool isPermissionError = code.contains('denied') ||
          code.contains('permission') ||
          code.contains('access');
      final String sourceName =
          source == ImageSource.camera ? 'camera' : 'photo gallery';

      _showSnackBar(
        isPermissionError
            ? 'Permission is required to access your $sourceName.'
            : 'Unable to access the $sourceName. Please try again.',
        action: isPermissionError
            ? SnackBarAction(
                label: 'Open Settings',
                onPressed: () {
                  unawaited(openAppSettings());
                },
              )
            : null,
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      _showSnackBar('Unable to pick image right now. Please try again.');
    } finally {
      if (mounted) {
        setState(() {
          _isPickingImage = false;
        });
      }
    }
  }

  Future<void> _toggleVoiceInput() async {
    if (!widget.enabled || widget.isStreaming || _isStartingVoice) {
      return;
    }

    if (_isListening) {
      _stopListeningUi();
      await _voiceService.stopListening();
      return;
    }

    _dictationPrefix = _textController.text.trimRight();
    setState(() {
      _isStartingVoice = true;
      _isListening = true;
    });
    unawaited(_micPulseController.repeat(reverse: true));

    try {
      await _voiceService.startListening(
        onResult: _handleVoiceResult,
        onDone: _handleVoiceDone,
        onError: _handleVoiceError,
      );
      if (!mounted || !_isListening || widget.isStreaming) {
        await _voiceService.stopListening();
        return;
      }
    } on VoiceInputException catch (error) {
      if (!mounted) {
        return;
      }
      _stopListeningUi();
      _showSnackBar(
        error.message,
        action: error.isPermissionPermanentlyDenied
            ? SnackBarAction(
                label: 'Open Settings',
                onPressed: () {
                  unawaited(openAppSettings());
                },
              )
            : null,
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      _stopListeningUi();
      _showSnackBar('Unable to start voice input. Please try again.');
    } finally {
      if (mounted) {
        setState(() {
          _isStartingVoice = false;
        });
      }
    }
  }

  void _handleVoiceResult(String recognizedWords) {
    if (!mounted || !_isListening) {
      return;
    }
    final String spoken = recognizedWords.trim();
    final String combined;
    if (_dictationPrefix.isEmpty) {
      combined = spoken;
    } else if (spoken.isEmpty) {
      combined = _dictationPrefix;
    } else {
      combined = '$_dictationPrefix $spoken';
    }

    _textController.value = TextEditingValue(
      text: combined,
      selection: TextSelection.collapsed(offset: combined.length),
    );
  }

  void _handleVoiceDone() {
    if (!mounted) {
      return;
    }
    _stopListeningUi();
  }

  void _handleVoiceError(String message) {
    if (!mounted) {
      return;
    }
    _stopListeningUi();
    _showSnackBar(message);
  }

  void _stopListeningUi() {
    _micPulseController.stop();
    _micPulseController.reset();
    if (mounted && _isListening) {
      setState(() {
        _isListening = false;
      });
    } else {
      _isListening = false;
    }
  }

  void _showSnackBar(String message, {SnackBarAction? action}) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: action,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final bool isDark = colorScheme.brightness == Brightness.dark;
    final bool showAttachmentStrip =
        widget.pendingImages.isNotEmpty || widget.isProcessingImages;

    final Color surfaceColor = isDark
        ? colorScheme.surfaceContainerLow
        : colorScheme.surfaceContainerLowest;
    final Color composerFillColor = isDark
        ? colorScheme.surfaceContainer
        : colorScheme.surfaceContainerLow;

    return Container(
      decoration: BoxDecoration(
        color: surfaceColor,
        border: Border(
          top: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (_isListening) ...<Widget>[
                Align(
                  alignment: Alignment.centerLeft,
                  child: _ListeningStatusPill(
                    pulseAnimation: _micPulseController,
                    onTapStop: () {
                      unawaited(_toggleVoiceInput());
                    },
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (showAttachmentStrip) ...<Widget>[
                SizedBox(
                  height: 82,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: widget.pendingImages.length +
                        (widget.isProcessingImages ? 1 : 0),
                    separatorBuilder: (BuildContext listContext, int index) =>
                        const SizedBox(width: 10),
                    itemBuilder: (BuildContext listContext, int index) {
                      if (index < widget.pendingImages.length) {
                        final PendingImageAttachment attachment =
                            widget.pendingImages[index];
                        return _PendingImageThumbnail(
                          attachment: attachment,
                          onRemove: widget.isStreaming
                              ? null
                              : () => widget.onRemoveImage(attachment.id),
                        );
                      }
                      return const _ProcessingImageChip();
                    },
                  ),
                ),
                const SizedBox(height: 8),
              ],
              Container(
                padding: const EdgeInsets.fromLTRB(4, 4, 6, 4),
                decoration: BoxDecoration(
                  color: composerFillColor,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: _isListening
                        ? colorScheme.error.withAlpha(140)
                        : colorScheme.outlineVariant,
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    IconButton(
                      onPressed: (!widget.enabled ||
                              widget.isStreaming ||
                              widget.isProcessingImages ||
                              _isPickingImage)
                          ? null
                          : () {
                              unawaited(_openImageSourceSheet());
                            },
                      tooltip: 'Attach image',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        Icons.add_photo_alternate_outlined,
                        color: (!widget.enabled || widget.isStreaming)
                            ? colorScheme.onSurfaceVariant.withAlpha(100)
                            : colorScheme.onSurfaceVariant,
                      ),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _textController,
                        focusNode: _focusNode,
                        enabled: widget.enabled,
                        minLines: 1,
                        maxLines: 5,
                        keyboardType: TextInputType.multiline,
                        textCapitalization: TextCapitalization.sentences,
                        textInputAction: TextInputAction.newline,
                        style: theme.textTheme.bodyLarge,
                        decoration: InputDecoration(
                          hintText: _isListening
                              ? 'Listening...'
                              : widget.hintText,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          filled: false,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 11,
                          ),
                        ),
                      ),
                    ),
                    _VoiceMicButton(
                      isListening: _isListening,
                      enabled: widget.enabled && !widget.isStreaming,
                      pulseAnimation: _micPulseController,
                      onPressed: () {
                        unawaited(_toggleVoiceInput());
                      },
                    ),
                    const SizedBox(width: 4),
                    _ComposerSubmitButton(
                      isStreaming: widget.isStreaming,
                      canSend: _canSend,
                      onSend: () {
                        unawaited(_handleSend());
                      },
                      onStopGenerating: widget.onStopGenerating,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ListeningStatusPill extends StatelessWidget {
  const _ListeningStatusPill({
    required this.pulseAnimation,
    required this.onTapStop,
  });

  final Animation<double> pulseAnimation;
  final VoidCallback onTapStop;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;

    return Material(
      color: colorScheme.errorContainer,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTapStop,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              AnimatedBuilder(
                animation: pulseAnimation,
                builder: (BuildContext dotContext, Widget? child) {
                  final int alpha = (120 + (pulseAnimation.value * 135))
                      .round()
                      .clamp(0, 255)
                      .toInt();
                  return Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: colorScheme.error.withAlpha(alpha),
                      shape: BoxShape.circle,
                    ),
                  );
                },
              ),
              const SizedBox(width: 8),
              Text(
                'Listening... Tap mic to stop',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colorScheme.onErrorContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PendingImageThumbnail extends StatelessWidget {
  const _PendingImageThumbnail({
    required this.attachment,
    required this.onRemove,
  });

  final PendingImageAttachment attachment;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final String thumbnailPath = attachment.processed.thumbnailPath;
    final String localPath = attachment.processed.localPath;

    return SizedBox(
      width: 72,
      height: 72,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          Positioned.fill(
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colorScheme.outlineVariant),
              ),
              child: Image.file(
                File(thumbnailPath),
                fit: BoxFit.cover,
                errorBuilder: (
                  BuildContext thumbContext,
                  Object error,
                  StackTrace? stackTrace,
                ) {
                  return Image.file(
                    File(localPath),
                    fit: BoxFit.cover,
                    errorBuilder: (
                      BuildContext fallbackContext,
                      Object fallbackError,
                      StackTrace? fallbackStack,
                    ) {
                      return Center(
                        child: Icon(
                          Icons.broken_image_outlined,
                          size: 22,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ),
          if (onRemove != null)
            Positioned(
              top: 4,
              right: 4,
              child: Tooltip(
                message: 'Remove image',
                child: Material(
                  color: Colors.black.withAlpha(175),
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: onRemove,
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(
                        Icons.close_rounded,
                        size: 14,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ProcessingImageChip extends StatelessWidget {
  const _ProcessingImageChip();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;

    return Container(
      width: 72,
      height: 72,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: colorScheme.primary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Adding',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _VoiceMicButton extends StatelessWidget {
  const _VoiceMicButton({
    required this.isListening,
    required this.enabled,
    required this.pulseAnimation,
    required this.onPressed,
  });

  final bool isListening;
  final bool enabled;
  final Animation<double> pulseAnimation;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;

    if (!isListening) {
      return IconButton(
        onPressed: enabled ? onPressed : null,
        tooltip: 'Voice input',
        visualDensity: VisualDensity.compact,
        icon: Icon(
          Icons.mic_none_outlined,
          color: enabled
              ? colorScheme.onSurfaceVariant
              : colorScheme.onSurfaceVariant.withAlpha(100),
        ),
      );
    }

    return AnimatedBuilder(
      animation: pulseAnimation,
      builder: (BuildContext animContext, Widget? child) {
        final double scale = 1.0 + (pulseAnimation.value * 0.08);
        final int bgAlpha =
            (45 + (pulseAnimation.value * 45)).round().clamp(0, 255).toInt();

        return Transform.scale(
          scale: scale,
          child: IconButton(
            onPressed: onPressed,
            tooltip: 'Stop voice input',
            visualDensity: VisualDensity.compact,
            style: IconButton.styleFrom(
              backgroundColor: colorScheme.error.withAlpha(bgAlpha),
              foregroundColor: colorScheme.error,
              shape: const CircleBorder(),
            ),
            icon: const Icon(Icons.mic),
          ),
        );
      },
    );
  }
}

class _ComposerSubmitButton extends StatelessWidget {
  const _ComposerSubmitButton({
    required this.isStreaming,
    required this.canSend,
    required this.onSend,
    required this.onStopGenerating,
  });

  final bool isStreaming;
  final bool canSend;
  final VoidCallback onSend;
  final VoidCallback onStopGenerating;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;

    if (isStreaming) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: IconButton.filled(
          onPressed: onStopGenerating,
          tooltip: 'Stop generating',
          style: IconButton.styleFrom(
            backgroundColor: colorScheme.error,
            foregroundColor: colorScheme.onError,
            minimumSize: const Size(40, 40),
            shape: const CircleBorder(),
          ),
          icon: const Icon(Icons.stop_rounded, size: 22),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: IconButton.filled(
        onPressed: canSend ? onSend : null,
        tooltip: 'Send message',
        style: IconButton.styleFrom(
          backgroundColor: colorScheme.primary,
          foregroundColor: colorScheme.onPrimary,
          disabledBackgroundColor: colorScheme.surfaceContainerHigh,
          disabledForegroundColor: colorScheme.onSurfaceVariant.withAlpha(120),
          minimumSize: const Size(40, 40),
          shape: const CircleBorder(),
        ),
        icon: const Icon(Icons.arrow_upward_rounded, size: 22),
      ),
    );
  }
}
