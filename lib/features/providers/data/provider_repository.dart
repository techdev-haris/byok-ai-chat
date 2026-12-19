import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/database.dart';
import '../../../core/models/models.dart';
import '../../../core/storage/storage.dart';

/// Persistence contract for AI providers, their model catalogs, and their
/// secure-storage API key references.
///
/// Security: raw API keys are never persisted in SQLite or returned from list
/// queries. All secret storage is delegated exclusively to [SecureKeyRepository].
abstract interface class ProviderRepository {
  /// Returns all configured providers ordered with the default provider first,
  /// then alphabetically by name.
  Future<List<AiProvider>> getAllProviders();

  /// Returns the provider matching [providerId], or `null` if not found.
  Future<AiProvider?> getProviderById(String providerId);

  /// Returns the current default provider, or `null` if none is configured.
  Future<AiProvider?> getDefaultProvider();

  /// Creates and persists a new provider and optionally saves its [apiKey] in
  /// secure storage.
  Future<AiProvider> createProvider({
    required String name,
    required String baseUrl,
    required ApiFormat apiFormat,
    String? apiKey,
    bool isDefault = false,
  });

  /// Updates an existing [provider] and optionally replaces or clears its
  /// stored API key.
  Future<AiProvider> updateProvider({
    required AiProvider provider,
    String? newApiKey,
    bool clearApiKey = false,
  });

  /// Marks [providerId] as the sole default provider.
  Future<void> setDefaultProvider(String providerId);

  /// Deletes [providerId] from SQLite and removes its associated secret from
  /// secure storage.
  Future<void> deleteProvider(String providerId);

  /// Returns `true` when [provider] has an API key stored in secure storage.
  Future<bool> hasStoredApiKey(AiProvider provider);

  /// Reads the stored API key for [provider] and returns a UI-safe masked label
  /// via [FlutterSecureKeyRepository.maskApiKey], or `null` if no key is stored.
  Future<String?> readMaskedApiKey(AiProvider provider);

  /// Returns all models belonging to [providerId], ordered with custom models
  /// first and then alphabetically by display name.
  Future<List<AiModel>> getModelsForProvider(String providerId);

  /// Replaces previously fetched (`is_custom = 0`) models for [providerId] with
  /// [fetchedModels] inside a single transaction while preserving all
  /// user-added custom models (`is_custom = 1`).
  Future<List<AiModel>> syncFetchedModels({
    required String providerId,
    required List<AiModel> fetchedModels,
  });

  /// Adds (or updates) a user-defined custom model for [providerId].
  Future<AiModel> addCustomModel({
    required String providerId,
    required String modelId,
    String? displayName,
    bool supportsVision = true,
    int? contextWindow,
  });

  /// Deletes a single model record by its primary key [modelRecordId].
  Future<void> deleteModel(String modelRecordId);
}

/// SQLite + [SecureKeyRepository] implementation of [ProviderRepository].
class SqliteProviderRepository implements ProviderRepository {
  SqliteProviderRepository({
    required AppDatabase appDatabase,
    required SecureKeyRepository secureKeyRepository,
    Uuid? uuid,
  })  : _appDatabase = appDatabase,
        _secureKeyRepository = secureKeyRepository,
        _uuid = uuid ?? const Uuid();

  static const String _providersOrderBy =
      '${ProviderColumns.isDefault} DESC, '
      '${ProviderColumns.name} COLLATE NOCASE ASC';

  static const String _modelsOrderBy =
      '${ProviderModelColumns.isCustom} DESC, '
      '${ProviderModelColumns.displayName} COLLATE NOCASE ASC';

  final AppDatabase _appDatabase;
  final SecureKeyRepository _secureKeyRepository;
  final Uuid _uuid;

  @override
  Future<List<AiProvider>> getAllProviders() async {
    try {
      final Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbTables.providers,
        orderBy: _providersOrderBy,
      );
      return rows.map(AiProvider.fromDbMap).toList(growable: false);
    } on AppDatabaseException {
      rethrow;
    } catch (error, stackTrace) {
      throw AppDatabaseException(
        'Failed to load configured providers.',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<AiProvider?> getProviderById(String providerId) async {
    final String normalizedId = providerId.trim();
    if (normalizedId.isEmpty) {
      return null;
    }

    try {
      final Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbTables.providers,
        where: '${ProviderColumns.id} = ?',
        whereArgs: <Object?>[normalizedId],
        limit: 1,
      );
      if (rows.isEmpty) {
        return null;
      }
      return AiProvider.fromDbMap(rows.first);
    } on AppDatabaseException {
      rethrow;
    } catch (error, stackTrace) {
      throw AppDatabaseException(
        'Failed to load provider "$normalizedId".',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<AiProvider?> getDefaultProvider() async {
    try {
      final Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbTables.providers,
        where: '${ProviderColumns.isDefault} = ?',
        whereArgs: const <Object?>[1],
        orderBy: '${ProviderColumns.updatedAt} DESC',
        limit: 1,
      );
      if (rows.isEmpty) {
        return null;
      }
      return AiProvider.fromDbMap(rows.first);
    } on AppDatabaseException {
      rethrow;
    } catch (error, stackTrace) {
      throw AppDatabaseException(
        'Failed to load default provider.',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<AiProvider> createProvider({
    required String name,
    required String baseUrl,
    required ApiFormat apiFormat,
    String? apiKey,
    bool isDefault = false,
  }) async {
    final String normalizedName = _requireNonEmpty(name, 'name');
    final String normalizedBaseUrl = _normalizeBaseUrl(baseUrl);
    final String providerId = _uuid.v4();
    final String keyRef = _secureKeyRepository.buildKeyRef(providerId);
    final String? trimmedApiKey = apiKey?.trim();
    final bool hasApiKey = trimmedApiKey != null && trimmedApiKey.isNotEmpty;

    if (hasApiKey) {
      await _secureKeyRepository.saveApiKey(
        keyRef: keyRef,
        apiKey: trimmedApiKey,
      );
    }

    try {
      return await _appDatabase.transaction<AiProvider>((Transaction txn) async {
        final List<Map<String, Object?>> existing = await txn.query(
          DbTables.providers,
          columns: const <String>[ProviderColumns.id],
          limit: 1,
        );
        final bool effectiveDefault = isDefault || existing.isEmpty;

        if (effectiveDefault) {
          await txn.update(
            DbTables.providers,
            const <String, Object?>{ProviderColumns.isDefault: 0},
            where: '${ProviderColumns.isDefault} = ?',
            whereArgs: const <Object?>[1],
          );
        }

        final DateTime now = DateTime.now();
        final AiProvider provider = AiProvider(
          id: providerId,
          name: normalizedName,
          baseUrl: normalizedBaseUrl,
          apiFormat: apiFormat,
          apiKeyRef: keyRef,
          isDefault: effectiveDefault,
          createdAt: now,
          updatedAt: now,
        );

        await txn.insert(
          DbTables.providers,
          provider.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
        return provider;
      });
    } catch (_) {
      if (hasApiKey) {
        await _bestEffortDeleteApiKey(keyRef);
      }
      rethrow;
    }
  }

  @override
  Future<AiProvider> updateProvider({
    required AiProvider provider,
    String? newApiKey,
    bool clearApiKey = false,
  }) async {
    final String normalizedId = _requireNonEmpty(provider.id, 'provider.id');
    final String normalizedName = _requireNonEmpty(provider.name, 'name');
    final String normalizedBaseUrl = _normalizeBaseUrl(provider.baseUrl);
    final String keyRef = provider.apiKeyRef.trim().isNotEmpty
        ? provider.apiKeyRef.trim()
        : _secureKeyRepository.buildKeyRef(normalizedId);

    final AiProvider updatedProvider = await _appDatabase.transaction<AiProvider>(
      (Transaction txn) async {
        final List<Map<String, Object?>> existingRows = await txn.query(
          DbTables.providers,
          where: '${ProviderColumns.id} = ?',
          whereArgs: <Object?>[normalizedId],
          limit: 1,
        );
        if (existingRows.isEmpty) {
          throw AppDatabaseException(
            'Cannot update provider "$normalizedId": record not found.',
          );
        }

        final AiProvider existing = AiProvider.fromDbMap(existingRows.first);
        final DateTime now = DateTime.now();

        bool effectiveDefault = provider.isDefault;
        if (effectiveDefault) {
          await txn.update(
            DbTables.providers,
            const <String, Object?>{ProviderColumns.isDefault: 0},
            where:
                '${ProviderColumns.isDefault} = ? AND ${ProviderColumns.id} != ?',
            whereArgs: <Object?>[1, normalizedId],
          );
        } else if (existing.isDefault) {
          final List<Map<String, Object?>> otherProviders = await txn.query(
            DbTables.providers,
            columns: const <String>[ProviderColumns.id],
            where: '${ProviderColumns.id} != ?',
            whereArgs: <Object?>[normalizedId],
            orderBy: '${ProviderColumns.updatedAt} DESC',
            limit: 1,
          );
          if (otherProviders.isNotEmpty) {
            final String promotedId =
                otherProviders.first[ProviderColumns.id] as String;
            await txn.update(
              DbTables.providers,
              const <String, Object?>{ProviderColumns.isDefault: 1},
              where: '${ProviderColumns.id} = ?',
              whereArgs: <Object?>[promotedId],
            );
          } else {
            effectiveDefault = true;
          }
        }

        final AiProvider next = existing.copyWith(
          name: normalizedName,
          baseUrl: normalizedBaseUrl,
          apiFormat: provider.apiFormat,
          apiKeyRef: keyRef,
          isDefault: effectiveDefault,
          updatedAt: now,
        );

        await txn.update(
          DbTables.providers,
          next.toDbMap(),
          where: '${ProviderColumns.id} = ?',
          whereArgs: <Object?>[normalizedId],
        );

        return next;
      },
    );

    if (clearApiKey) {
      await _secureKeyRepository.deleteApiKey(keyRef);
    } else {
      final String? trimmedNewApiKey = newApiKey?.trim();
      if (trimmedNewApiKey != null && trimmedNewApiKey.isNotEmpty) {
        await _secureKeyRepository.saveApiKey(
          keyRef: keyRef,
          apiKey: trimmedNewApiKey,
        );
      }
    }

    return updatedProvider;
  }

  @override
  Future<void> setDefaultProvider(String providerId) async {
    final String normalizedId = _requireNonEmpty(providerId, 'providerId');

    await _appDatabase.transaction<void>((Transaction txn) async {
      final List<Map<String, Object?>> existing = await txn.query(
        DbTables.providers,
        columns: const <String>[ProviderColumns.id],
        where: '${ProviderColumns.id} = ?',
        whereArgs: <Object?>[normalizedId],
        limit: 1,
      );
      if (existing.isEmpty) {
        throw AppDatabaseException(
          'Cannot set default provider "$normalizedId": record not found.',
        );
      }

      await txn.update(
        DbTables.providers,
        const <String, Object?>{ProviderColumns.isDefault: 0},
        where: '${ProviderColumns.isDefault} = ?',
        whereArgs: const <Object?>[1],
      );

      await txn.update(
        DbTables.providers,
        <String, Object?>{
          ProviderColumns.isDefault: 1,
          ProviderColumns.updatedAt: DateTime.now().millisecondsSinceEpoch,
        },
        where: '${ProviderColumns.id} = ?',
        whereArgs: <Object?>[normalizedId],
      );
    });
  }

  @override
  Future<void> deleteProvider(String providerId) async {
    final String normalizedId = _requireNonEmpty(providerId, 'providerId');

    final String? apiKeyRef = await _appDatabase.transaction<String?>(
      (Transaction txn) async {
        final List<Map<String, Object?>> rows = await txn.query(
          DbTables.providers,
          columns: const <String>[
            ProviderColumns.apiKeyRef,
            ProviderColumns.isDefault,
          ],
          where: '${ProviderColumns.id} = ?',
          whereArgs: <Object?>[normalizedId],
          limit: 1,
        );
        if (rows.isEmpty) {
          return null;
        }

        final Map<String, Object?> row = rows.first;
        final String? storedKeyRef = row[ProviderColumns.apiKeyRef] as String?;
        final bool wasDefault =
            ((row[ProviderColumns.isDefault] as num?)?.toInt() ?? 0) != 0;

        await txn.delete(
          DbTables.providers,
          where: '${ProviderColumns.id} = ?',
          whereArgs: <Object?>[normalizedId],
        );

        if (wasDefault) {
          final List<Map<String, Object?>> remaining = await txn.query(
            DbTables.providers,
            columns: const <String>[ProviderColumns.id],
            orderBy: '${ProviderColumns.updatedAt} DESC',
            limit: 1,
          );
          if (remaining.isNotEmpty) {
            final String promotedId =
                remaining.first[ProviderColumns.id] as String;
            await txn.update(
              DbTables.providers,
              const <String, Object?>{ProviderColumns.isDefault: 1},
              where: '${ProviderColumns.id} = ?',
              whereArgs: <Object?>[promotedId],
            );
          }
        }

        return storedKeyRef;
      },
    );

    if (apiKeyRef != null && apiKeyRef.trim().isNotEmpty) {
      await _secureKeyRepository.deleteApiKey(apiKeyRef);
    }
  }

  @override
  Future<bool> hasStoredApiKey(AiProvider provider) async {
    final String keyRef = provider.apiKeyRef.trim();
    if (keyRef.isEmpty) {
      return false;
    }
    return _secureKeyRepository.hasApiKey(keyRef);
  }

  @override
  Future<String?> readMaskedApiKey(AiProvider provider) async {
    final String keyRef = provider.apiKeyRef.trim();
    if (keyRef.isEmpty) {
      return null;
    }

    final String? rawKey = await _secureKeyRepository.readApiKey(keyRef);
    if (rawKey == null || rawKey.isEmpty) {
      return null;
    }

    final String masked = FlutterSecureKeyRepository.maskApiKey(rawKey);
    return masked.isEmpty ? null : masked;
  }

  @override
  Future<List<AiModel>> getModelsForProvider(String providerId) async {
    final String normalizedId = providerId.trim();
    if (normalizedId.isEmpty) {
      return const <AiModel>[];
    }

    try {
      final Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbTables.providerModels,
        where: '${ProviderModelColumns.providerId} = ?',
        whereArgs: <Object?>[normalizedId],
        orderBy: _modelsOrderBy,
      );
      return rows.map(AiModel.fromDbMap).toList(growable: false);
    } on AppDatabaseException {
      rethrow;
    } catch (error, stackTrace) {
      throw AppDatabaseException(
        'Failed to load models for provider "$normalizedId".',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<List<AiModel>> syncFetchedModels({
    required String providerId,
    required List<AiModel> fetchedModels,
  }) async {
    final String normalizedProviderId = _requireNonEmpty(
      providerId,
      'providerId',
    );

    return _appDatabase.transaction<List<AiModel>>((Transaction txn) async {
      final List<Map<String, Object?>> customRows = await txn.query(
        DbTables.providerModels,
        columns: const <String>[
          ProviderModelColumns.id,
          ProviderModelColumns.modelId,
        ],
        where:
            '${ProviderModelColumns.providerId} = ? AND ${ProviderModelColumns.isCustom} = ?',
        whereArgs: <Object?>[normalizedProviderId, 1],
      );

      final Set<String> seenModelIds = <String>{
        for (final Map<String, Object?> row in customRows)
          (row[ProviderModelColumns.modelId] as String).trim(),
      };
      final Set<String> seenRecordIds = <String>{
        for (final Map<String, Object?> row in customRows)
          (row[ProviderModelColumns.id] as String).trim(),
      };

      await txn.delete(
        DbTables.providerModels,
        where:
            '${ProviderModelColumns.providerId} = ? AND ${ProviderModelColumns.isCustom} = ?',
        whereArgs: <Object?>[normalizedProviderId, 0],
      );

      final Batch batch = txn.batch();
      for (final AiModel model in fetchedModels) {
        final String normalizedModelId = model.modelId.trim();
        if (normalizedModelId.isEmpty ||
            !seenModelIds.add(normalizedModelId)) {
          continue;
        }

        final String candidateId = model.id.trim();
        final String recordId =
            candidateId.isNotEmpty && !seenRecordIds.contains(candidateId)
                ? candidateId
                : _uuid.v4();
        seenRecordIds.add(recordId);

        final String resolvedDisplayName = model.displayName.trim().isNotEmpty
            ? model.displayName.trim()
            : normalizedModelId;

        final AiModel persisted = model.copyWith(
          id: recordId,
          providerId: normalizedProviderId,
          modelId: normalizedModelId,
          displayName: resolvedDisplayName,
          isCustom: false,
        );

        batch.insert(
          DbTables.providerModels,
          persisted.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      await batch.commit(noResult: true);

      final List<Map<String, Object?>> rows = await txn.query(
        DbTables.providerModels,
        where: '${ProviderModelColumns.providerId} = ?',
        whereArgs: <Object?>[normalizedProviderId],
        orderBy: _modelsOrderBy,
      );
      return rows.map(AiModel.fromDbMap).toList(growable: false);
    });
  }

  @override
  Future<AiModel> addCustomModel({
    required String providerId,
    required String modelId,
    String? displayName,
    bool supportsVision = true,
    int? contextWindow,
  }) async {
    final String normalizedProviderId = _requireNonEmpty(
      providerId,
      'providerId',
    );
    final String normalizedModelId = _requireNonEmpty(modelId, 'modelId');
    final String resolvedDisplayName =
        displayName != null && displayName.trim().isNotEmpty
            ? displayName.trim()
            : normalizedModelId;

    return _appDatabase.transaction<AiModel>((Transaction txn) async {
      final List<Map<String, Object?>> existingRows = await txn.query(
        DbTables.providerModels,
        where:
            '${ProviderModelColumns.providerId} = ? AND ${ProviderModelColumns.modelId} = ?',
        whereArgs: <Object?>[normalizedProviderId, normalizedModelId],
        limit: 1,
      );

      if (existingRows.isNotEmpty) {
        final AiModel existing = AiModel.fromDbMap(existingRows.first);
        final AiModel updated = existing.copyWith(
          displayName: resolvedDisplayName,
          isCustom: true,
          supportsVision: supportsVision,
          contextWindow: contextWindow,
          clearContextWindow: contextWindow == null,
        );
        await txn.update(
          DbTables.providerModels,
          updated.toDbMap(),
          where: '${ProviderModelColumns.id} = ?',
          whereArgs: <Object?>[existing.id],
        );
        return updated;
      }

      final AiModel created = AiModel(
        id: _uuid.v4(),
        providerId: normalizedProviderId,
        modelId: normalizedModelId,
        displayName: resolvedDisplayName,
        isCustom: true,
        supportsVision: supportsVision,
        contextWindow: contextWindow,
        createdAt: DateTime.now(),
      );

      await txn.insert(
        DbTables.providerModels,
        created.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.abort,
      );
      return created;
    });
  }

  @override
  Future<void> deleteModel(String modelRecordId) async {
    final String normalizedId = _requireNonEmpty(
      modelRecordId,
      'modelRecordId',
    );

    await _appDatabase.transaction<void>((Transaction txn) async {
      await txn.delete(
        DbTables.providerModels,
        where: '${ProviderModelColumns.id} = ?',
        whereArgs: <Object?>[normalizedId],
      );
    });
  }

  String _requireNonEmpty(String value, String fieldName) {
    final String normalized = value.trim();
    if (normalized.isEmpty) {
      throw ArgumentError('$fieldName must not be empty.', fieldName);
    }
    return normalized;
  }

  String _normalizeBaseUrl(String baseUrl) {
    final String normalized = _requireNonEmpty(baseUrl, 'baseUrl')
        .replaceAll(RegExp(r'/+$'), '');
    if (normalized.isEmpty) {
      throw ArgumentError('baseUrl must not be empty.', 'baseUrl');
    }
    return normalized;
  }

  Future<void> _bestEffortDeleteApiKey(String keyRef) async {
    try {
      await _secureKeyRepository.deleteApiKey(keyRef);
    } catch (_) {
      // Best-effort cleanup after a failed provider insert; preserve original
      // database exception.
    }
  }
}

/// Riverpod provider exposing the [ProviderRepository] implementation.
final Provider<ProviderRepository> providerRepositoryProvider =
    Provider<ProviderRepository>(
  (Ref ref) => SqliteProviderRepository(
    appDatabase: ref.watch(appDatabaseProvider),
    secureKeyRepository: ref.watch(secureKeyRepositoryProvider),
  ),
);
