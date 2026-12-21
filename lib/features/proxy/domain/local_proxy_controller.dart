import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/models/models.dart';
import '../../../core/network/network.dart';
import '../../../core/proxy/proxy.dart';
import '../../../core/storage/storage.dart';
import '../../providers/data/provider_repository.dart';
import '../data/client_sync_service.dart';

const String _proxyKeyIdentity = 'local_proxy';
const String _proxyPortPreference = 'local_proxy_port';
const String _proxyAutoStartPreference = 'local_proxy_auto_start';
const String _proxyRequireAuthPreference = 'local_proxy_require_auth';
const int _defaultProxyPort = 8765;

class LocalProxyState {
  const LocalProxyState({
    this.port = _defaultProxyPort,
    this.proxyKey,
    this.isLoading = false,
    this.isRunning = false,
    this.autoStart = false,
    this.requireAuth = true,
    this.isTesting = false,
    this.testMessage,
    this.testSucceeded,
    this.agyByomPath,
    this.isSyncing = false,
    this.syncMessage,
    this.syncSucceeded,
    this.errorMessage,
  });

  final int port;
  final String? proxyKey;
  final bool isLoading;
  final bool isRunning;
  final bool autoStart;
  final bool requireAuth;
  final bool isTesting;
  final String? testMessage;
  final bool? testSucceeded;
  final String? agyByomPath;
  final bool isSyncing;
  final String? syncMessage;
  final bool? syncSucceeded;
  final String? errorMessage;

  String get baseUrl => 'http://127.0.0.1:$port/v1';
  bool get hasAgyByom => agyByomPath != null && agyByomPath!.isNotEmpty;

  LocalProxyState copyWith({
    int? port,
    String? proxyKey,
    bool clearProxyKey = false,
    bool? isLoading,
    bool? isRunning,
    bool? autoStart,
    bool? requireAuth,
    bool? isTesting,
    String? testMessage,
    bool? testSucceeded,
    bool clearTestResult = false,
    String? agyByomPath,
    bool clearAgyByomPath = false,
    bool? isSyncing,
    String? syncMessage,
    bool? syncSucceeded,
    bool clearSyncResult = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return LocalProxyState(
      port: port ?? this.port,
      proxyKey: clearProxyKey ? null : (proxyKey ?? this.proxyKey),
      isLoading: isLoading ?? this.isLoading,
      isRunning: isRunning ?? this.isRunning,
      autoStart: autoStart ?? this.autoStart,
      requireAuth: requireAuth ?? this.requireAuth,
      isTesting: isTesting ?? this.isTesting,
      testMessage: clearTestResult ? null : (testMessage ?? this.testMessage),
      testSucceeded:
          clearTestResult ? null : (testSucceeded ?? this.testSucceeded),
      agyByomPath:
          clearAgyByomPath ? null : (agyByomPath ?? this.agyByomPath),
      isSyncing: isSyncing ?? this.isSyncing,
      syncMessage: clearSyncResult ? null : (syncMessage ?? this.syncMessage),
      syncSucceeded:
          clearSyncResult ? null : (syncSucceeded ?? this.syncSucceeded),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class LocalProxyController extends Notifier<LocalProxyState> {
  static const ProxyClientSyncService _syncService = ProxyClientSyncService();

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
    try {
      final SharedPreferences preferences =
          await SharedPreferences.getInstance();
      final int savedPort =
          preferences.getInt(_proxyPortPreference) ?? _defaultProxyPort;
      final bool autoStart =
          preferences.getBool(_proxyAutoStartPreference) ?? false;
      final bool requireAuth =
          preferences.getBool(_proxyRequireAuthPreference) ?? true;
      final String key = await _ensureProxyKey();
      final String? agyByomPath = await _syncService.detectAgyByomExecutable();

      state = state.copyWith(
        port: _normalizePort(savedPort),
        proxyKey: key,
        autoStart: autoStart,
        requireAuth: requireAuth,
        agyByomPath: agyByomPath,
        clearAgyByomPath: agyByomPath == null,
        isLoading: false,
        clearError: true,
      );

      if (autoStart && !state.isRunning) {
        await start();
      }
    } catch (error) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Failed to load proxy settings: $error',
      );
    }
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
    state = state.copyWith(
      port: parsed,
      clearError: true,
      clearTestResult: true,
    );
  }

  Future<void> setAutoStart(bool enabled) async {
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_proxyAutoStartPreference, enabled);
    state = state.copyWith(autoStart: enabled);
  }

  Future<void> setRequireAuth(bool enabled) async {
    final bool wasRunning = state.isRunning;
    if (wasRunning) {
      await stop();
    }
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_proxyRequireAuthPreference, enabled);
    state = state.copyWith(requireAuth: enabled, clearTestResult: true);
    if (wasRunning) {
      await start();
    }
  }

  Future<void> start() async {
    if (state.isRunning || state.isLoading) {
      return;
    }
    state = state.copyWith(
      isLoading: true,
      clearError: true,
      clearTestResult: true,
    );
    try {
      final String key = state.proxyKey ?? await _ensureProxyKey();
      final LocalAiProxyServer server = LocalAiProxyServer(
        aiClient: ref.read(aiClientServiceProvider),
        dio: ref.read(dioProvider),
        providerRepository: ref.read(providerRepositoryProvider),
        secureKeyRepository: _secureKeyRepository,
        proxyKeyRef: _proxyKeyRef,
        port: state.port,
        requireAuth: state.requireAuth,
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
        errorMessage:
            'Could not start proxy on port ${state.port}: $error',
      );
    }
  }

  Future<void> stop() async {
    final LocalAiProxyServer? server = _server;
    _server = null;
    await server?.close();
    state = state.copyWith(
      isRunning: false,
      isLoading: false,
      clearError: true,
      clearTestResult: true,
    );
  }

  Future<void> regenerateKey() async {
    final String generated = _generateProxyKey();
    await _secureKeyRepository.saveApiKey(
      keyRef: _proxyKeyRef,
      apiKey: generated,
    );
    state = state.copyWith(
      proxyKey: generated,
      clearError: true,
      clearTestResult: true,
      clearSyncResult: true,
    );
  }

  /// Sends a live loopback health + `/v1/models` check against the running
  /// proxy server to confirm connectivity and count exposed models.
  Future<void> testProxy() async {
    if (!state.isRunning) {
      state = state.copyWith(
        testSucceeded: false,
        testMessage: 'Start the proxy before testing it.',
      );
      return;
    }

    state = state.copyWith(isTesting: true, clearTestResult: true);
    try {
      final Dio dio = ref.read(dioProvider);
      final Map<String, String> headers = <String, String>{
        if (state.requireAuth && state.proxyKey != null)
          'Authorization': 'Bearer ${state.proxyKey}',
      };
      final Response<Object?> response = await dio.get<Object?>(
        '${state.baseUrl}/models',
        options: Options(
          headers: headers,
          responseType: ResponseType.json,
          validateStatus: (_) => true,
        ),
      );

      if (response.statusCode != 200) {
        state = state.copyWith(
          isTesting: false,
          testSucceeded: false,
          testMessage:
              'Proxy returned HTTP ${response.statusCode ?? 'unknown'}.',
        );
        return;
      }

      int modelCount = 0;
      final Object? data = response.data;
      if (data is Map<Object?, Object?> && data['data'] is List<Object?>) {
        modelCount = (data['data'] as List<Object?>).length;
      }

      state = state.copyWith(
        isTesting: false,
        testSucceeded: true,
        testMessage: modelCount == 0
            ? 'Proxy is reachable on ${state.baseUrl}, but 0 models are '
                'cached yet. Fetch or add models in Manage AI Providers.'
            : 'Proxy healthy on ${state.baseUrl} ($modelCount model '
                'entry/entries exposed).',
      );
    } catch (error) {
      state = state.copyWith(
        isTesting: false,
        testSucceeded: false,
        testMessage: AiClientException.sanitizeMessage(
          'Proxy test failed: $error',
        ),
      );
    }
  }

  /// Re-checks whether `agy-byom` is installed on this desktop.
  Future<void> refreshAgyByomStatus() async {
    final String? path = await _syncService.detectAgyByomExecutable();
    state = state.copyWith(
      agyByomPath: path,
      clearAgyByomPath: path == null,
    );
  }

  /// Registers all configured provider models into `agy-byom` and syncs
  /// Antigravity (and optionally VS Code).
  Future<void> syncToAgyByom({
    bool unlockOrchestrator = true,
    bool syncVsCode = true,
  }) async {
    if (state.isSyncing) return;

    state = state.copyWith(isSyncing: true, clearSyncResult: true);

    if (!state.isRunning) {
      await start();
      if (!state.isRunning) {
        state = state.copyWith(
          isSyncing: false,
          syncSucceeded: false,
          syncMessage: state.errorMessage ??
              'Start the local proxy before syncing to agy-byom.',
        );
        return;
      }
    }

    final List<String> modelIds = await _collectNamespacedModelIds();
    final String key = state.proxyKey ?? await _ensureProxyKey();
    final ProxySyncResult result = await _syncService.syncToAgyByom(
      baseUrl: state.baseUrl,
      proxyKey: key,
      modelIds: modelIds,
      requireAuth: state.requireAuth,
      unlockOrchestrator: unlockOrchestrator,
      syncVsCode: syncVsCode,
    );

    state = state.copyWith(
      isSyncing: false,
      syncSucceeded: result.isSuccess,
      syncMessage: result.message,
    );
  }

  /// Asks `agy-byom` to restart Antigravity so newly synced models appear.
  Future<void> restartAntigravity() async {
    if (state.isSyncing) return;
    state = state.copyWith(isSyncing: true, clearSyncResult: true);
    final ProxySyncResult result = await _syncService.restartAntigravity();
    state = state.copyWith(
      isSyncing: false,
      syncSucceeded: result.isSuccess,
      syncMessage: result.message,
    );
  }

  Future<List<String>> _collectNamespacedModelIds() async {
    final ProviderRepository repo = ref.read(providerRepositoryProvider);
    final List<AiProvider> providers = await repo.getAllProviders();
    final List<String> ids = <String>[];
    final Set<String> seen = <String>{};

    for (final AiProvider provider in providers) {
      final List<AiModel> models = await repo.getModelsForProvider(provider.id);
      for (final AiModel model in models) {
        final String raw = model.modelId.trim();
        if (raw.isEmpty) continue;
        final String namespaced =
            LocalAiProxyServer.namespacedModelId(provider, raw);
        if (seen.add(namespaced)) {
          ids.add(namespaced);
        }
      }
    }
    return ids;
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
