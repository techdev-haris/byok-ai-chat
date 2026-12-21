import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/network/network.dart';
import '../../../core/proxy/proxy.dart';
import '../../../core/storage/storage.dart';
import '../../providers/data/provider_repository.dart';

const String _proxyKeyIdentity = 'local_proxy';
const String _proxyPortPreference = 'local_proxy_port';
const int _defaultProxyPort = 8765;

class LocalProxyState {
  const LocalProxyState({
    this.port = _defaultProxyPort,
    this.proxyKey,
    this.isLoading = false,
    this.isRunning = false,
    this.errorMessage,
  });

  final int port;
  final String? proxyKey;
  final bool isLoading;
  final bool isRunning;
  final String? errorMessage;

  LocalProxyState copyWith({
    int? port,
    String? proxyKey,
    bool clearProxyKey = false,
    bool? isLoading,
    bool? isRunning,
    String? errorMessage,
    bool clearError = false,
  }) {
    return LocalProxyState(
      port: port ?? this.port,
      proxyKey: clearProxyKey ? null : (proxyKey ?? this.proxyKey),
      isLoading: isLoading ?? this.isLoading,
      isRunning: isRunning ?? this.isRunning,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class LocalProxyController extends Notifier<LocalProxyState> {
  LocalAiProxyServer? _server;
  late final SecureKeyRepository _secureKeyRepository;
  late final String _proxyKeyRef;

  @override
  LocalProxyState build() {
    _secureKeyRepository = ref.read(secureKeyRepositoryProvider);
    _proxyKeyRef = _secureKeyRepository.buildKeyRef(_proxyKeyIdentity);
    ref.onDispose(() {
      final LocalAiProxyServer? server = _server;
      if (server != null) {
        unawaited(server.close());
      }
    });
    unawaited(_loadSettings());
    return const LocalProxyState(isLoading: true);
  }

  Future<void> _loadSettings() async {
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final int savedPort = preferences.getInt(_proxyPortPreference) ?? _defaultProxyPort;
    final String key = await _ensureProxyKey();
    state = state.copyWith(
      port: _normalizePort(savedPort),
      proxyKey: key,
      isLoading: false,
      clearError: true,
    );
  }

  Future<String> _ensureProxyKey() async {
    final String? stored = await _secureKeyRepository.readApiKey(_proxyKeyRef);
    if (stored != null && stored.isNotEmpty) {
      return stored;
    }
    final String generated = _generateProxyKey();
    await _secureKeyRepository.saveApiKey(
      keyRef: _proxyKeyRef,
      apiKey: generated,
    );
    return generated;
  }

  Future<void> setPort(String rawPort) async {
    final int? parsed = int.tryParse(rawPort.trim());
    if (parsed == null || parsed < 1024 || parsed > 65535) {
      state = state.copyWith(
        errorMessage: 'Port must be between 1024 and 65535.',
      );
      return;
    }
    if (state.isRunning) {
      await stop();
    }
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    await preferences.setInt(_proxyPortPreference, parsed);
    state = state.copyWith(port: parsed, clearError: true);
  }

  Future<void> start() async {
    if (state.isRunning || state.isLoading) {
      return;
    }
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final String key = state.proxyKey ?? await _ensureProxyKey();
      final LocalAiProxyServer server = LocalAiProxyServer(
        aiClient: ref.read(aiClientServiceProvider),
        providerRepository: ref.read(providerRepositoryProvider),
        secureKeyRepository: _secureKeyRepository,
        proxyKeyRef: _proxyKeyRef,
        port: state.port,
      );
      await server.start();
      _server = server;
      state = state.copyWith(
        proxyKey: key,
        isLoading: false,
        isRunning: true,
        clearError: true,
      );
    } catch (error) {
      state = state.copyWith(
        isLoading: false,
        isRunning: false,
        errorMessage: 'Could not start proxy: $error',
      );
    }
  }

  Future<void> stop() async {
    final LocalAiProxyServer? server = _server;
    _server = null;
    await server?.close();
    state = state.copyWith(isRunning: false, isLoading: false, clearError: true);
  }

  Future<void> regenerateKey() async {
    final String generated = _generateProxyKey();
    await _secureKeyRepository.saveApiKey(
      keyRef: _proxyKeyRef,
      apiKey: generated,
    );
    state = state.copyWith(proxyKey: generated, clearError: true);
  }

  int _normalizePort(int port) {
    if (port < 1024 || port > 65535) {
      return _defaultProxyPort;
    }
    return port;
  }

  String _generateProxyKey() {
    final Random random = Random.secure();
    final List<int> bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return 'byok_${base64UrlEncode(bytes).replaceAll('=', '')}';
  }
}

final NotifierProvider<LocalProxyController, LocalProxyState>
    localProxyControllerProvider =
    NotifierProvider<LocalProxyController, LocalProxyState>(
  LocalProxyController.new,
);
