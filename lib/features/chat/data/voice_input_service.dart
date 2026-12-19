import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// User-facing exception thrown when voice input cannot be started or
/// microphone permissions are unavailable.
@immutable
class VoiceInputException implements Exception {
  const VoiceInputException(
    this.message, {
    this.isPermissionPermanentlyDenied = false,
  });

  /// Human-readable error message safe to display in the UI.
  final String message;

  /// Whether microphone permission is permanently denied and must be enabled
  /// from OS app settings.
  final bool isPermissionPermanentlyDenied;

  @override
  String toString() {
    return 'VoiceInputException('
        'message: $message, '
        'isPermissionPermanentlyDenied: $isPermissionPermanentlyDenied'
        ')';
  }
}

/// Thin wrapper around [SpeechToText] and microphone runtime permissions for
/// real-time voice dictation in chat input.
class VoiceInputService {
  VoiceInputService({SpeechToText? speechToText})
      : _speech = speechToText ?? SpeechToText();

  final SpeechToText _speech;
  bool _isInitialized = false;
  VoidCallback? _onDone;
  ValueChanged<String>? _onError;

  /// Whether the speech recognizer is currently actively listening.
  bool get isListening => _speech.isListening;

  /// Requests microphone permission if needed, initializes the speech engine
  /// lazily, and begins live dictation streaming partial and final transcripts
  /// to [onResult].
  ///
  /// Throws [VoiceInputException] if permission is denied or speech
  /// recognition is unavailable on this device.
  Future<bool> startListening({
    required ValueChanged<String> onResult,
    VoidCallback? onDone,
    ValueChanged<String>? onError,
    String? localeId,
  }) async {
    await _ensureMicrophonePermission();

    _onDone = null;
    _onError = null;

    if (!_isInitialized) {
      final bool available;
      try {
        available = await _speech.initialize(
          onStatus: _handleStatus,
          onError: _handleError,
        );
      } catch (_) {
        throw const VoiceInputException(
          'Unable to initialize speech recognition on this device.',
        );
      }

      if (!available) {
        throw const VoiceInputException(
          'Speech recognition is not available on this device.',
        );
      }
      _isInitialized = true;
    }

    if (_speech.isListening) {
      await _speech.stop();
    }

    _onDone = onDone;
    _onError = onError;

    try {
      await _speech.listen(
        onResult: (SpeechRecognitionResult result) {
          onResult(result.recognizedWords);
          if (result.finalResult) {
            _notifyDone();
          }
        },
        localeId: localeId,
        listenOptions: SpeechListenOptions(
          partialResults: true,
          cancelOnError: true,
          listenMode: ListenMode.dictation,
        ),
      );
      return _speech.isListening;
    } catch (_) {
      _onDone = null;
      _onError = null;
      throw const VoiceInputException(
        'Failed to start voice input. Please try again.',
      );
    }
  }

  /// Gracefully stops listening and lets the recognizer finalize pending audio.
  Future<void> stopListening() async {
    _onDone = null;
    _onError = null;
    if (!_isInitialized) {
      return;
    }
    try {
      if (_speech.isListening) {
        await _speech.stop();
      }
    } catch (_) {
      // Ignore platform stop races when audio session has already closed.
    }
  }

  /// Immediately aborts listening and discards any in-progress recognition.
  Future<void> cancelListening() async {
    _onDone = null;
    _onError = null;
    if (!_isInitialized) {
      return;
    }
    try {
      await _speech.cancel();
    } catch (_) {
      // Ignore platform cancel races during teardown.
    }
  }

  Future<void> _ensureMicrophonePermission() async {
    PermissionStatus status;
    try {
      status = await Permission.microphone.status;
      if (status.isDenied || status.isRestricted) {
        status = await Permission.microphone.request();
      }
    } catch (_) {
      // On desktop platforms where permission_handler may be unsupported,
      // delegate permission handling to the underlying speech plugin.
      return;
    }

    if (status.isGranted || status.isLimited) {
      return;
    }

    if (status.isPermanentlyDenied) {
      throw const VoiceInputException(
        'Microphone access is permanently denied. Enable microphone permission in app settings to use voice input.',
        isPermissionPermanentlyDenied: true,
      );
    }

    throw const VoiceInputException(
      'Microphone permission is required for voice input.',
    );
  }

  void _handleStatus(String status) {
    if (status == SpeechToText.doneStatus ||
        status == SpeechToText.notListeningStatus) {
      _notifyDone();
    }
  }

  void _handleError(SpeechRecognitionError error) {
    final ValueChanged<String>? errorCallback = _onError;
    _onError = null;
    _onDone = null;
    if (errorCallback != null) {
      errorCallback(_friendlySpeechError(error.errorMsg));
    }
  }

  void _notifyDone() {
    final VoidCallback? doneCallback = _onDone;
    if (doneCallback != null) {
      _onDone = null;
      doneCallback();
    }
  }

  String _friendlySpeechError(String rawError) {
    final String normalized = rawError.trim().toLowerCase();
    if (normalized.contains('permission')) {
      return 'Microphone permission is required for voice input.';
    }
    if (normalized.contains('no_match') || normalized.contains('speech_timeout')) {
      return 'No speech was detected. Please try speaking again.';
    }
    if (normalized.contains('network')) {
      return 'Voice recognition requires a network connection on this device.';
    }
    if (normalized.contains('busy')) {
      return 'Speech recognizer is busy. Please try again in a moment.';
    }
    if (normalized.isEmpty) {
      return 'Voice recognition stopped due to an unknown error.';
    }
    return 'Voice recognition error: $rawError';
  }
}

/// Riverpod provider exposing [VoiceInputService] with automatic cleanup on
/// container disposal.
final Provider<VoiceInputService> voiceInputServiceProvider =
    Provider<VoiceInputService>(
  (Ref ref) {
    final VoiceInputService service = VoiceInputService();
    ref.onDispose(() {
      unawaited(service.cancelListening());
    });
    return service;
  },
);
