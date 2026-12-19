import 'package:collection/collection.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/models.dart';
import '../../../core/network/network.dart';
import '../data/provider_repository.dart';

/// View-model pairing a persisted [AiProvider] with its cached/custom [models]
/// and a UI-safe masked API key label (never the raw secret).
@immutable
class ProviderWithModels {
  const ProviderWithModels({
    required this.provider,
    this.models = const <AiModel>[],
    this.maskedApiKey,
  });

  final AiProvider provider;
  final List<AiModel> models;
  final String? maskedApiKey;

  /// Whether this provider currently has an API key stored in secure storage.
  bool get hasApiKey => maskedApiKey != null && maskedApiKey!.isNotEmpty;

  ProviderWithModels copyWith({
    AiProvider? provider,
    List<AiModel>? models,
    String? maskedApiKey,
    bool clearMaskedApiKey = false,
  }) {
    return ProviderWithModels(
      provider: provider ?? this.provider,
      models: models ?? this.models,
      maskedApiKey:
          clearMaskedApiKey ? null : (maskedApiKey ?? this.maskedApiKey),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is ProviderWithModels &&
        other.provider == provider &&
        listEquals(other.models, models) &&
        other.maskedApiKey == maskedApiKey;
  }

  @override
  int get hashCode => Object.hash(
        provider,
        Object.hashAll(models),
        maskedApiKey,
      );

  @override
  String toString() {
    return 'ProviderWithModels('
        'providerId: ${provider.id}, '
        'modelCount: ${models.length}, '
        'hasApiKey: $hasApiKey'
        ')';
  }
}

/// Manages the full list of configured AI providers, their models, and
/// provider connectivity / catalog sync operations.
class ProvidersController extends AsyncNotifier<List<ProviderWithModels>> {
  ProviderRepository get _repository => ref.read(providerRepositoryProvider);

  AiClientService get _aiClientService => ref.read(aiClientServiceProvider);

  @override
  Future<List<ProviderWithModels>> build() {
    final ProviderRepository repository = ref.watch(providerRepositoryProvider);
    return _loadAll(repository);
  }

  /// Reloads all providers, models, and masked key labels from persistence.
  Future<void> refresh() async {
    state = const AsyncValue<List<ProviderWithModels>>.loading();
    state = await AsyncValue.guard<List<ProviderWithModels>>(
      () => _loadAll(_repository),
    );
  }

  /// Creates a new provider and refreshes controller state.
  Future<AiProvider> createProvider({
    required String name,
    required String baseUrl,
    required ApiFormat apiFormat,
    String? apiKey,
    bool isDefault = false,
  }) async {
    final AiProvider created = await _repository.createProvider(
      name: name,
      baseUrl: baseUrl,
      apiFormat: apiFormat,
      apiKey: apiKey,
      isDefault: isDefault,
    );
    await _reloadSilently();
    return created;
  }

  /// Updates an existing provider and refreshes controller state.
  Future<AiProvider> updateProvider({
    required AiProvider provider,
    String? newApiKey,
    bool clearApiKey = false,
  }) async {
    final AiProvider updated = await _repository.updateProvider(
      provider: provider,
      newApiKey: newApiKey,
      clearApiKey: clearApiKey,
    );
    await _reloadSilently();
    return updated;
  }

  /// Marks [providerId] as the default provider and refreshes controller state.
  Future<void> setDefaultProvider(String providerId) async {
    await _repository.setDefaultProvider(providerId);
    await _reloadSilently();
  }

  /// Deletes [providerId] and its stored secret, then refreshes controller state.
  Future<void> deleteProvider(String providerId) async {
    await _repository.deleteProvider(providerId);
    await _reloadSilently();
  }

  /// Fetches the remote model catalog for [provider], syncs it to SQLite while
  /// preserving custom models, refreshes controller state, and returns the
  /// merged model list.
  Future<List<AiModel>> fetchAndSyncModels({
    required AiProvider provider,
    String? apiKeyOverride,
    CancelToken? cancelToken,
  }) async {
    final List<AiModel> fetchedModels = await _aiClientService.fetchModels(
      provider: provider,
      apiKeyOverride: apiKeyOverride,
      cancelToken: cancelToken,
    );
    final List<AiModel> syncedModels = await _repository.syncFetchedModels(
      providerId: provider.id,
      fetchedModels: fetchedModels,
    );
    await _reloadSilently();
    return syncedModels;
  }

  /// Adds a user-defined custom model for [providerId] and refreshes state.
  Future<AiModel> addCustomModel({
    required String providerId,
    required String modelId,
    String? displayName,
    bool supportsVision = true,
    int? contextWindow,
  }) async {
    final AiModel created = await _repository.addCustomModel(
      providerId: providerId,
      modelId: modelId,
      displayName: displayName,
      supportsVision: supportsVision,
      contextWindow: contextWindow,
    );
    await _reloadSilently();
    return created;
  }

  /// Deletes a model record by [modelRecordId] and refreshes state.
  Future<void> deleteModel(String modelRecordId) async {
    await _repository.deleteModel(modelRecordId);
    await _reloadSilently();
  }

  /// Tests connectivity and credentials against [provider] without mutating
  /// persisted or in-memory provider state.
  Future<ConnectionTestResult> testConnection({
    required AiProvider provider,
    String? apiKeyOverride,
    CancelToken? cancelToken,
  }) {
    return _aiClientService.testConnection(
      provider: provider,
      apiKeyOverride: apiKeyOverride,
      cancelToken: cancelToken,
    );
  }

  Future<void> _reloadSilently() async {
    final List<ProviderWithModels> updated = await _loadAll(_repository);
    state = AsyncValue<List<ProviderWithModels>>.data(updated);
  }

  Future<List<ProviderWithModels>> _loadAll(
    ProviderRepository repository,
  ) async {
    final List<AiProvider> providers = await repository.getAllProviders();
    return Future.wait<ProviderWithModels>(
      providers.map((AiProvider provider) async {
        final List<AiModel> models =
            await repository.getModelsForProvider(provider.id);
        final String? maskedApiKey =
            await repository.readMaskedApiKey(provider);
        return ProviderWithModels(
          provider: provider,
          models: models,
          maskedApiKey: maskedApiKey,
        );
      }),
    );
  }
}

/// Primary Riverpod provider for managing configured AI providers and models.
final AsyncNotifierProvider<ProvidersController, List<ProviderWithModels>>
    providersControllerProvider =
    AsyncNotifierProvider<ProvidersController, List<ProviderWithModels>>(
  ProvidersController.new,
);

/// Derived provider resolving a single [ProviderWithModels] by `providerId`.
final ProviderFamily<ProviderWithModels?, String>
    providerWithModelsByIdProvider =
    Provider.family<ProviderWithModels?, String>(
  (Ref ref, String providerId) {
    final List<ProviderWithModels>? items =
        ref.watch(providersControllerProvider).valueOrNull;
    return items?.firstWhereOrNull(
      (ProviderWithModels item) => item.provider.id == providerId,
    );
  },
);
