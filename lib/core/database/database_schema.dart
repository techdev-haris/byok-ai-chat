import 'package:sqflite/sqflite.dart';

/// SQLite table names for the local BYOK AI Chat database.
abstract final class DbTables {
  static const String providers = 'providers';
  static const String providerModels = 'provider_models';
  static const String chats = 'chats';
  static const String messages = 'messages';
  static const String messageImages = 'message_images';
}

/// SQLite index names for the local BYOK AI Chat database.
abstract final class DbIndexes {
  static const String providerModelsProviderId =
      'idx_provider_models_provider_id';
  static const String chatsPinnedUpdated = 'idx_chats_pinned_updated';
  static const String chatsTitle = 'idx_chats_title';
  static const String messagesChatSeq = 'idx_messages_chat_seq';
  static const String messageImagesMessageOrder =
      'idx_message_images_message_order';
}

/// Allowed values for `providers.api_format` enforced by SQLite `CHECK`.
abstract final class DbApiFormatValues {
  static const String openaiCompatible = 'openai_compatible';
  static const String openaiResponses = 'openai_responses';
  static const String gemini = 'gemini';
  static const String anthropic = 'anthropic';
}

/// Allowed values for `messages.role` enforced by SQLite `CHECK`.
abstract final class DbMessageRoleValues {
  static const String user = 'user';
  static const String assistant = 'assistant';
  static const String system = 'system';
}

/// Column names for the `providers` table.
///
/// Security: raw API keys are never stored in SQLite; [apiKeyRef] holds only
/// an opaque lookup reference for `flutter_secure_storage`.
abstract final class ProviderColumns {
  static const String id = 'id';
  static const String name = 'name';
  static const String baseUrl = 'base_url';
  static const String apiFormat = 'api_format';
  static const String apiKeyRef = 'api_key_ref';
  static const String isDefault = 'is_default';
  static const String createdAt = 'created_at';
  static const String updatedAt = 'updated_at';
}

/// Column names for the `provider_models` table.
abstract final class ProviderModelColumns {
  static const String id = 'id';
  static const String providerId = 'provider_id';
  static const String modelId = 'model_id';
  static const String displayName = 'display_name';
  static const String isCustom = 'is_custom';
  static const String supportsVision = 'supports_vision';
  static const String contextWindow = 'context_window';
  static const String createdAt = 'created_at';
}

/// Column names for the `chats` table.
abstract final class ChatColumns {
  static const String id = 'id';
  static const String title = 'title';
  static const String systemPrompt = 'system_prompt';
  static const String temperature = 'temperature';
  static const String providerId = 'provider_id';
  static const String modelId = 'model_id';
  static const String isPinned = 'is_pinned';
  static const String messageCount = 'message_count';
  static const String createdAt = 'created_at';
  static const String updatedAt = 'updated_at';
}

/// Column names for the `messages` table.
abstract final class MessageColumns {
  static const String id = 'id';
  static const String chatId = 'chat_id';
  static const String role = 'role';
  static const String content = 'content';
  static const String tokensUsed = 'tokens_used';
  static const String finishReason = 'finish_reason';
  static const String errorMessage = 'error_message';
  static const String sequenceNumber = 'sequence_number';
  static const String createdAt = 'created_at';
}

/// Column names for the `message_images` table.
abstract final class MessageImageColumns {
  static const String id = 'id';
  static const String messageId = 'message_id';
  static const String localPath = 'local_path';
  static const String thumbnailPath = 'thumbnail_path';
  static const String mimeType = 'mime_type';
  static const String sizeBytes = 'size_bytes';
  static const String width = 'width';
  static const String height = 'height';
  static const String sortOrder = 'sort_order';
  static const String createdAt = 'created_at';
}

/// Database metadata and DDL statements for the local SQLite schema.
abstract final class DatabaseSchema {
  /// Database file name stored inside `sqflite`'s databases directory.
  static const String databaseName = 'byok_ai_chat.db';

  /// Current SQLite schema version.
  static const int databaseVersion = 2;

  /// DDL for creating the `providers` table.
  static const String createProvidersTable = '''
CREATE TABLE IF NOT EXISTS ${DbTables.providers} (
  ${ProviderColumns.id} TEXT PRIMARY KEY,
  ${ProviderColumns.name} TEXT NOT NULL,
  ${ProviderColumns.baseUrl} TEXT NOT NULL,
  ${ProviderColumns.apiFormat} TEXT NOT NULL CHECK(
    ${ProviderColumns.apiFormat} IN (
      '${DbApiFormatValues.openaiCompatible}',
      '${DbApiFormatValues.openaiResponses}',
      '${DbApiFormatValues.gemini}',
      '${DbApiFormatValues.anthropic}'
    )
  ),
  ${ProviderColumns.apiKeyRef} TEXT NOT NULL,
  ${ProviderColumns.isDefault} INTEGER NOT NULL DEFAULT 0 CHECK(
    ${ProviderColumns.isDefault} IN (0, 1)
  ),
  ${ProviderColumns.createdAt} INTEGER NOT NULL,
  ${ProviderColumns.updatedAt} INTEGER NOT NULL
)
''';

  /// DDL for creating the `provider_models` table.
  static const String createProviderModelsTable = '''
CREATE TABLE IF NOT EXISTS ${DbTables.providerModels} (
  ${ProviderModelColumns.id} TEXT PRIMARY KEY,
  ${ProviderModelColumns.providerId} TEXT NOT NULL,
  ${ProviderModelColumns.modelId} TEXT NOT NULL,
  ${ProviderModelColumns.displayName} TEXT NOT NULL,
  ${ProviderModelColumns.isCustom} INTEGER NOT NULL DEFAULT 0 CHECK(
    ${ProviderModelColumns.isCustom} IN (0, 1)
  ),
  ${ProviderModelColumns.supportsVision} INTEGER NOT NULL DEFAULT 0 CHECK(
    ${ProviderModelColumns.supportsVision} IN (0, 1)
  ),
  ${ProviderModelColumns.contextWindow} INTEGER,
  ${ProviderModelColumns.createdAt} INTEGER NOT NULL,
  UNIQUE(${ProviderModelColumns.providerId}, ${ProviderModelColumns.modelId}),
  FOREIGN KEY (${ProviderModelColumns.providerId})
    REFERENCES ${DbTables.providers}(${ProviderColumns.id})
    ON DELETE CASCADE
)
''';

  /// DDL for creating the `chats` table.
  ///
  /// `model_id` is intentionally stored as a plain nullable `TEXT` string
  /// rather than a foreign key to `provider_models(id)` so refreshing or
  /// replacing a provider's model catalog never breaks existing chat records.
  static const String createChatsTable = '''
CREATE TABLE IF NOT EXISTS ${DbTables.chats} (
  ${ChatColumns.id} TEXT PRIMARY KEY,
  ${ChatColumns.title} TEXT NOT NULL,
  ${ChatColumns.systemPrompt} TEXT,
  ${ChatColumns.temperature} REAL NOT NULL DEFAULT 0.7 CHECK(
    ${ChatColumns.temperature} >= 0.0 AND ${ChatColumns.temperature} <= 2.0
  ),
  ${ChatColumns.providerId} TEXT,
  ${ChatColumns.modelId} TEXT,
  ${ChatColumns.isPinned} INTEGER NOT NULL DEFAULT 0 CHECK(
    ${ChatColumns.isPinned} IN (0, 1)
  ),
  ${ChatColumns.messageCount} INTEGER NOT NULL DEFAULT 0 CHECK(
    ${ChatColumns.messageCount} >= 0
  ),
  ${ChatColumns.createdAt} INTEGER NOT NULL,
  ${ChatColumns.updatedAt} INTEGER NOT NULL,
  FOREIGN KEY (${ChatColumns.providerId})
    REFERENCES ${DbTables.providers}(${ProviderColumns.id})
    ON DELETE SET NULL
)
''';

  /// DDL for creating the `messages` table.
  static const String createMessagesTable = '''
CREATE TABLE IF NOT EXISTS ${DbTables.messages} (
  ${MessageColumns.id} TEXT PRIMARY KEY,
  ${MessageColumns.chatId} TEXT NOT NULL,
  ${MessageColumns.role} TEXT NOT NULL CHECK(
    ${MessageColumns.role} IN (
      '${DbMessageRoleValues.user}',
      '${DbMessageRoleValues.assistant}',
      '${DbMessageRoleValues.system}'
    )
  ),
  ${MessageColumns.content} TEXT NOT NULL DEFAULT '',
  ${MessageColumns.tokensUsed} INTEGER CHECK(
    ${MessageColumns.tokensUsed} IS NULL OR ${MessageColumns.tokensUsed} >= 0
  ),
  ${MessageColumns.finishReason} TEXT,
  ${MessageColumns.errorMessage} TEXT,
  ${MessageColumns.sequenceNumber} INTEGER NOT NULL CHECK(
    ${MessageColumns.sequenceNumber} >= 0
  ),
  ${MessageColumns.createdAt} INTEGER NOT NULL,
  FOREIGN KEY (${MessageColumns.chatId})
    REFERENCES ${DbTables.chats}(${ChatColumns.id})
    ON DELETE CASCADE
)
''';

  /// DDL for creating the normalized `message_images` table.
  ///
  /// Normalized with `ON DELETE CASCADE` for referential integrity and to avoid
  /// relying on SQLite's optional JSON1 extension across Android/iOS builds.
  static const String createMessageImagesTable = '''
CREATE TABLE IF NOT EXISTS ${DbTables.messageImages} (
  ${MessageImageColumns.id} TEXT PRIMARY KEY,
  ${MessageImageColumns.messageId} TEXT NOT NULL,
  ${MessageImageColumns.localPath} TEXT NOT NULL,
  ${MessageImageColumns.thumbnailPath} TEXT,
  ${MessageImageColumns.mimeType} TEXT NOT NULL,
  ${MessageImageColumns.sizeBytes} INTEGER NOT NULL CHECK(
    ${MessageImageColumns.sizeBytes} >= 0
  ),
  ${MessageImageColumns.width} INTEGER CHECK(
    ${MessageImageColumns.width} IS NULL OR ${MessageImageColumns.width} > 0
  ),
  ${MessageImageColumns.height} INTEGER CHECK(
    ${MessageImageColumns.height} IS NULL OR ${MessageImageColumns.height} > 0
  ),
  ${MessageImageColumns.sortOrder} INTEGER NOT NULL DEFAULT 0 CHECK(
    ${MessageImageColumns.sortOrder} >= 0
  ),
  ${MessageImageColumns.createdAt} INTEGER NOT NULL,
  FOREIGN KEY (${MessageImageColumns.messageId})
    REFERENCES ${DbTables.messages}(${MessageColumns.id})
    ON DELETE CASCADE
)
''';

  /// Ordered table creation statements respecting foreign-key dependencies.
  static const List<String> createTableStatements = <String>[
    createProvidersTable,
    createProviderModelsTable,
    createChatsTable,
    createMessagesTable,
    createMessageImagesTable,
  ];

  /// Index on `provider_models(provider_id)`.
  static const String createProviderModelsProviderIdIndex = '''
CREATE INDEX IF NOT EXISTS ${DbIndexes.providerModelsProviderId}
ON ${DbTables.providerModels} (${ProviderModelColumns.providerId})
''';

  /// Composite index on `chats(is_pinned DESC, updated_at DESC)`.
  static const String createChatsPinnedUpdatedIndex = '''
CREATE INDEX IF NOT EXISTS ${DbIndexes.chatsPinnedUpdated}
ON ${DbTables.chats} (
  ${ChatColumns.isPinned} DESC,
  ${ChatColumns.updatedAt} DESC
)
''';

  /// Index on `chats(title)`.
  static const String createChatsTitleIndex = '''
CREATE INDEX IF NOT EXISTS ${DbIndexes.chatsTitle}
ON ${DbTables.chats} (${ChatColumns.title})
''';

  /// Composite index on `messages(chat_id, sequence_number ASC)`.
  static const String createMessagesChatSeqIndex = '''
CREATE INDEX IF NOT EXISTS ${DbIndexes.messagesChatSeq}
ON ${DbTables.messages} (
  ${MessageColumns.chatId},
  ${MessageColumns.sequenceNumber} ASC
)
''';

  /// Composite index on `message_images(message_id, sort_order ASC)`.
  static const String createMessageImagesMessageOrderIndex = '''
CREATE INDEX IF NOT EXISTS ${DbIndexes.messageImagesMessageOrder}
ON ${DbTables.messageImages} (
  ${MessageImageColumns.messageId},
  ${MessageImageColumns.sortOrder} ASC
)
''';

  /// Index creation statements executed after all tables exist.
  static const List<String> createIndexStatements = <String>[
    createProviderModelsProviderIdIndex,
    createChatsPinnedUpdatedIndex,
    createChatsTitleIndex,
    createMessagesChatSeqIndex,
    createMessageImagesMessageOrderIndex,
  ];
}

/// Lifecycle creation and incremental schema migration coordinator.
abstract final class DatabaseMigrations {
  /// Incremental SQL statements keyed by target schema version (> 2).
  static const Map<int, List<String>> _versionMigrations =
      <int, List<String>>{};

  static const String _providersV2TempTable = '${DbTables.providers}_v2_new';

  /// Creates all tables and indexes for a new database inside a single [Batch].
  static Future<void> onCreate(Database db, int version) async {
    final Batch batch = db.batch();
    for (final String statement in DatabaseSchema.createTableStatements) {
      batch.execute(statement);
    }
    for (final String statement in DatabaseSchema.createIndexStatements) {
      batch.execute(statement);
    }
    await batch.commit(noResult: true);
  }

  /// Handles `sqflite` `onUpgrade` callbacks by delegating to [migrate].
  static Future<void> onUpgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    await migrate(db, oldVersion, newVersion);
  }

  /// Executes incremental migrations from [oldVersion] up to [newVersion].
  static Future<void> migrate(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion >= newVersion) {
      return;
    }

    for (int targetVersion = oldVersion + 1;
        targetVersion <= newVersion;
        targetVersion++) {
      if (targetVersion == 2) {
        await _migrateV1ToV2(db);
        continue;
      }

      final List<String>? statements = _versionMigrations[targetVersion];
      if (statements == null || statements.isEmpty) {
        continue;
      }

      final Batch batch = db.batch();
      for (final String statement in statements) {
        batch.execute(statement);
      }
      await batch.commit(noResult: true);
    }
  }

  /// Migrates v1 -> v2 by rebuilding `providers` with the 4-format `CHECK`
  /// constraint (`openai_compatible`, `openai_responses`, `gemini`, `anthropic`).
  ///
  /// Because `sqflite` runs `onUpgrade` inside an open transaction while
  /// `PRAGMA foreign_keys = ON` is active, child rows referencing `providers`
  /// are snapshotted, detached before `DROP TABLE`, and restored afterward so
  /// the table swap never fails a foreign-key check and preserves 100% of
  /// existing `provider_models` and `chats.provider_id` links.
  static Future<void> _migrateV1ToV2(Database db) async {
    final List<Map<String, Object?>> existingProviders = await db.query(
      DbTables.providers,
      columns: <String>[ProviderColumns.id],
    );
    final Set<String> existingProviderIds = <String>{};
    for (final Map<String, Object?> row in existingProviders) {
      final Object? id = row[ProviderColumns.id];
      if (id is String) {
        existingProviderIds.add(id);
      }
    }

    final List<Map<String, Object?>> savedProviderModels = await db.query(
      DbTables.providerModels,
    );
    final List<Map<String, Object?>> savedChatProviderLinks = await db.query(
      DbTables.chats,
      columns: <String>[ChatColumns.id, ChatColumns.providerId],
      where: '${ChatColumns.providerId} IS NOT NULL',
    );

    await db.execute('DROP TABLE IF EXISTS $_providersV2TempTable');
    await db.execute('''
CREATE TABLE $_providersV2TempTable (
  ${ProviderColumns.id} TEXT PRIMARY KEY,
  ${ProviderColumns.name} TEXT NOT NULL,
  ${ProviderColumns.baseUrl} TEXT NOT NULL,
  ${ProviderColumns.apiFormat} TEXT NOT NULL CHECK(
    ${ProviderColumns.apiFormat} IN (
      '${DbApiFormatValues.openaiCompatible}',
      '${DbApiFormatValues.openaiResponses}',
      '${DbApiFormatValues.gemini}',
      '${DbApiFormatValues.anthropic}'
    )
  ),
  ${ProviderColumns.apiKeyRef} TEXT NOT NULL,
  ${ProviderColumns.isDefault} INTEGER NOT NULL DEFAULT 0 CHECK(
    ${ProviderColumns.isDefault} IN (0, 1)
  ),
  ${ProviderColumns.createdAt} INTEGER NOT NULL,
  ${ProviderColumns.updatedAt} INTEGER NOT NULL
)
''');

    await db.execute('''
INSERT INTO $_providersV2TempTable (
  ${ProviderColumns.id},
  ${ProviderColumns.name},
  ${ProviderColumns.baseUrl},
  ${ProviderColumns.apiFormat},
  ${ProviderColumns.apiKeyRef},
  ${ProviderColumns.isDefault},
  ${ProviderColumns.createdAt},
  ${ProviderColumns.updatedAt}
)
SELECT
  ${ProviderColumns.id},
  ${ProviderColumns.name},
  ${ProviderColumns.baseUrl},
  ${ProviderColumns.apiFormat},
  ${ProviderColumns.apiKeyRef},
  ${ProviderColumns.isDefault},
  ${ProviderColumns.createdAt},
  ${ProviderColumns.updatedAt}
FROM ${DbTables.providers}
''');

    // Detach child FK references explicitly before DROP TABLE so SQLite never
    // raises FOREIGN KEY constraint failed under PRAGMA foreign_keys = ON.
    if (savedProviderModels.isNotEmpty) {
      await db.delete(DbTables.providerModels);
    }
    if (savedChatProviderLinks.isNotEmpty) {
      await db.update(
        DbTables.chats,
        <String, Object?>{ChatColumns.providerId: null},
        where: '${ChatColumns.providerId} IS NOT NULL',
      );
    }

    await db.execute('DROP TABLE ${DbTables.providers}');
    await db.execute(
      'ALTER TABLE $_providersV2TempTable RENAME TO ${DbTables.providers}',
    );

    if (savedProviderModels.isEmpty && savedChatProviderLinks.isEmpty) {
      return;
    }

    final Batch restoreBatch = db.batch();
    bool hasRestoreOperations = false;

    for (final Map<String, Object?> row in savedProviderModels) {
      final Object? providerId = row[ProviderModelColumns.providerId];
      if (providerId is String && existingProviderIds.contains(providerId)) {
        restoreBatch.insert(
          DbTables.providerModels,
          Map<String, Object?>.of(row),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        hasRestoreOperations = true;
      }
    }

    for (final Map<String, Object?> link in savedChatProviderLinks) {
      final Object? chatId = link[ChatColumns.id];
      final Object? providerId = link[ChatColumns.providerId];
      if (chatId is String &&
          providerId is String &&
          existingProviderIds.contains(providerId)) {
        restoreBatch.update(
          DbTables.chats,
          <String, Object?>{
            ChatColumns.providerId: providerId,
          },
          where: '${ChatColumns.id} = ?',
          whereArgs: <Object?>[chatId],
        );
        hasRestoreOperations = true;
      }
    }

    if (hasRestoreOperations) {
      await restoreBatch.commit(noResult: true);
    }
  }
}
