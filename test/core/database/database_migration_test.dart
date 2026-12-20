import 'package:byok_ai_chat/core/database/app_database.dart';
import 'package:byok_ai_chat/core/database/database_schema.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

const String _createProvidersV1Table = '''
CREATE TABLE IF NOT EXISTS ${DbTables.providers} (
  ${ProviderColumns.id} TEXT PRIMARY KEY,
  ${ProviderColumns.name} TEXT NOT NULL,
  ${ProviderColumns.baseUrl} TEXT NOT NULL,
  ${ProviderColumns.apiFormat} TEXT NOT NULL CHECK(
    ${ProviderColumns.apiFormat} IN (
      '${DbApiFormatValues.openaiCompatible}',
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

Map<String, Object?> _providerRow({
  required String id,
  required String name,
  required String baseUrl,
  required String apiFormat,
  int isDefault = 0,
  int timestamp = 1700000000000,
}) {
  return <String, Object?>{
    ProviderColumns.id: id,
    ProviderColumns.name: name,
    ProviderColumns.baseUrl: baseUrl,
    ProviderColumns.apiFormat: apiFormat,
    ProviderColumns.apiKeyRef: 'key_ref_$id',
    ProviderColumns.isDefault: isDefault,
    ProviderColumns.createdAt: timestamp,
    ProviderColumns.updatedAt: timestamp,
  };
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  group('DatabaseSchema v2 and DatabaseMigrations', () {
    test(
      'fresh v2 schema allows all 4 DbApiFormatValues and rejects invalid format',
      () async {
        final AppDatabase appDatabase = AppDatabase.forTesting(
          databaseFactory: databaseFactoryFfi,
          path: inMemoryDatabasePath,
        );
        addTearDown(appDatabase.close);

        final Database db = await appDatabase.database;

        const List<String> allFormats = <String>[
          DbApiFormatValues.openaiCompatible,
          DbApiFormatValues.openaiResponses,
          DbApiFormatValues.gemini,
          DbApiFormatValues.anthropic,
        ];

        for (int index = 0; index < allFormats.length; index++) {
          final String format = allFormats[index];
          await db.insert(
            DbTables.providers,
            _providerRow(
              id: 'provider-$index',
              name: 'Provider $index',
              baseUrl: 'https://example.com/v1/$index',
              apiFormat: format,
              isDefault: index == 0 ? 1 : 0,
            ),
          );
        }

        final List<Map<String, Object?>> storedRows = await db.query(
          DbTables.providers,
          orderBy: '${ProviderColumns.id} ASC',
        );
        expect(storedRows, hasLength(4));
        expect(
          storedRows
              .map((Map<String, Object?> row) => row[ProviderColumns.apiFormat])
              .toList(),
          equals(allFormats),
        );

        await expectLater(
          db.insert(
            DbTables.providers,
            _providerRow(
              id: 'provider-invalid',
              name: 'Invalid Provider',
              baseUrl: 'https://invalid.example.com/v1',
              apiFormat: 'unsupported_format',
            ),
          ),
          throwsA(isA<DatabaseException>()),
        );
      },
    );

    test(
      'v1 to v2 migration preserves providers, provider_models, and chats while enabling openai_responses',
      () async {
        final Database db = await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(
            version: 1,
            singleInstance: false,
            onConfigure: (Database database) async {
              await database.execute('PRAGMA foreign_keys = ON');
            },
            onCreate: (Database database, int version) async {
              await database.execute(_createProvidersV1Table);
              await database.execute(DatabaseSchema.createProviderModelsTable);
              await database.execute(DatabaseSchema.createChatsTable);
              await database.execute(DatabaseSchema.createMessagesTable);
              await database.execute(DatabaseSchema.createMessageImagesTable);
              for (final String statement
                  in DatabaseSchema.createIndexStatements) {
                await database.execute(statement);
              }
            },
          ),
        );
        addTearDown(db.close);

        final List<Map<String, Object?>> fkStatus = await db.rawQuery(
          'PRAGMA foreign_keys',
        );
        expect(fkStatus.single.values.single, 1);

        final Map<String, Object?> existingProvider = _providerRow(
          id: 'prov-openrouter',
          name: 'OpenRouter',
          baseUrl: 'https://openrouter.ai/api/v1',
          apiFormat: DbApiFormatValues.openaiCompatible,
          isDefault: 1,
          timestamp: 1700000001000,
        );
        await db.insert(DbTables.providers, existingProvider);

        final Map<String, Object?> existingModel = <String, Object?>{
          ProviderModelColumns.id: 'pm-1',
          ProviderModelColumns.providerId: 'prov-openrouter',
          ProviderModelColumns.modelId: 'openai/gpt-4o-mini',
          ProviderModelColumns.displayName: 'GPT-4o mini',
          ProviderModelColumns.isCustom: 0,
          ProviderModelColumns.supportsVision: 1,
          ProviderModelColumns.contextWindow: 128000,
          ProviderModelColumns.createdAt: 1700000002000,
        };
        await db.insert(DbTables.providerModels, existingModel);

        final Map<String, Object?> existingChat = <String, Object?>{
          ChatColumns.id: 'chat-1',
          ChatColumns.title: 'Migration Preservation Chat',
          ChatColumns.systemPrompt: 'Be concise.',
          ChatColumns.temperature: 0.7,
          ChatColumns.providerId: 'prov-openrouter',
          ChatColumns.modelId: 'openai/gpt-4o-mini',
          ChatColumns.isPinned: 1,
          ChatColumns.messageCount: 2,
          ChatColumns.createdAt: 1700000003000,
          ChatColumns.updatedAt: 1700000004000,
        };
        await db.insert(DbTables.chats, existingChat);

        // Confirm v1 schema rejects `openai_responses` before migration.
        await expectLater(
          db.insert(
            DbTables.providers,
            _providerRow(
              id: 'prov-openai-v1-check',
              name: 'OpenAI',
              baseUrl: 'https://api.openai.com/v1',
              apiFormat: DbApiFormatValues.openaiResponses,
            ),
          ),
          throwsA(isA<DatabaseException>()),
        );

        await DatabaseMigrations.migrate(db, 1, 2);

        final List<Map<String, Object?>> migratedProviders = await db.query(
          DbTables.providers,
          where: '${ProviderColumns.id} = ?',
          whereArgs: <Object?>['prov-openrouter'],
        );
        expect(migratedProviders, hasLength(1));
        expect(migratedProviders.single, equals(existingProvider));

        final List<Map<String, Object?>> migratedModels = await db.query(
          DbTables.providerModels,
          where: '${ProviderModelColumns.id} = ?',
          whereArgs: <Object?>['pm-1'],
        );
        expect(migratedModels, hasLength(1));
        expect(migratedModels.single, equals(existingModel));

        final List<Map<String, Object?>> migratedChats = await db.query(
          DbTables.chats,
          where: '${ChatColumns.id} = ?',
          whereArgs: <Object?>['chat-1'],
        );
        expect(migratedChats, hasLength(1));
        expect(migratedChats.single, equals(existingChat));
        expect(
          migratedChats.single[ChatColumns.providerId],
          equals('prov-openrouter'),
        );

        final Map<String, Object?> newResponsesProvider = _providerRow(
          id: 'prov-openai',
          name: 'OpenAI',
          baseUrl: 'https://api.openai.com/v1',
          apiFormat: DbApiFormatValues.openaiResponses,
          timestamp: 1700000005000,
        );
        await db.insert(DbTables.providers, newResponsesProvider);

        final List<Map<String, Object?>> insertedResponsesProvider =
            await db.query(
          DbTables.providers,
          where: '${ProviderColumns.id} = ?',
          whereArgs: <Object?>['prov-openai'],
        );
        expect(insertedResponsesProvider, hasLength(1));
        expect(insertedResponsesProvider.single, equals(newResponsesProvider));

        await expectLater(
          db.insert(
            DbTables.providers,
            _providerRow(
              id: 'prov-invalid-after-migration',
              name: 'Invalid',
              baseUrl: 'https://invalid.example.com/v1',
              apiFormat: 'invalid_format',
            ),
          ),
          throwsA(isA<DatabaseException>()),
        );

        final List<Map<String, Object?>> foreignKeyViolations =
            await db.rawQuery('PRAGMA foreign_key_check');
        expect(foreignKeyViolations, isEmpty);
      },
    );
  });
}
