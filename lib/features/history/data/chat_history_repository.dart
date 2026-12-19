import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/database.dart';
import '../../../core/models/models.dart';
import '../../../core/utils/image_processor.dart';

/// Persistence contract for chat sessions, conversation messages, and their
/// attached local image metadata.
abstract interface class ChatHistoryRepository {
  /// Returns persisted chats ordered by `is_pinned DESC, updated_at DESC`.
  ///
  /// When [searchQuery] is non-empty, matches chats whose title OR any message
  /// content contains [searchQuery].
  Future<List<ChatSession>> getChats({String? searchQuery});

  /// Returns the chat session matching [chatId], or `null` if not found.
  Future<ChatSession?> getChatById(String chatId);

  /// Creates and persists a new [ChatSession].
  Future<ChatSession> createChat({
    String title = 'New Chat',
    String? systemPrompt,
    double temperature = 0.7,
    String? providerId,
    String? modelId,
  });

  /// Persists edits to an existing [ChatSession] and returns the updated row.
  Future<ChatSession> updateChat(ChatSession session);

  /// Renames the chat identified by [chatId] to [title].
  Future<ChatSession> renameChat({
    required String chatId,
    required String title,
  });

  /// Toggles the pinned status of [chatId] and returns the updated session.
  Future<ChatSession> togglePinChat(String chatId);

  /// Updates per-chat configuration fields for [chatId].
  Future<ChatSession> updateChatSettings({
    required String chatId,
    String? systemPrompt,
    bool clearSystemPrompt = false,
    double? temperature,
    String? providerId,
    bool clearProvider = false,
    String? modelId,
    bool clearModel = false,
  });

  /// Deletes [chatId] (cascading to messages and message image rows) and
  /// performs best-effort cleanup of associated local image files on disk.
  Future<void> deleteChat(String chatId);

  /// Deletes all chats and performs best-effort cleanup of all persisted local
  /// chat image files on disk.
  Future<void> deleteAllChats();

  /// Returns all messages for [chatId] ordered by `sequence_number ASC`,
  /// hydrated with their ordered [ChatMessageImage] attachments.
  Future<List<ChatMessage>> getMessagesForChat(String chatId);

  /// Appends a new message (with optional [images]) to [chatId] atomically,
  /// updating `chats.message_count` and `chats.updated_at`.
  Future<ChatMessage> appendMessage({
    required String chatId,
    required MessageRole role,
    required String content,
    List<ProcessedImageResult> images = const <ProcessedImageResult>[],
    int? tokensUsed,
    String? finishReason,
    String? errorMessage,
  });

  /// Updates an existing message (for example when streaming finishes, stops,
  /// or fails) and refreshes the parent chat's `updated_at` timestamp.
  Future<ChatMessage> updateMessage({
    required String messageId,
    String? content,
    int? tokensUsed,
    String? finishReason,
    String? errorMessage,
    bool clearErrorMessage = false,
  });

  /// Deletes [messageId], decrements the parent chat's `message_count`
  /// (clamped to `>= 0`), and cleans up any associated local image files.
  Future<void> deleteMessage(String messageId);
}

/// SQLite implementation of [ChatHistoryRepository].
class SqliteChatHistoryRepository implements ChatHistoryRepository {
  SqliteChatHistoryRepository({
    required AppDatabase appDatabase,
    required ImageProcessor imageProcessor,
    Uuid? uuid,
  })  : _appDatabase = appDatabase,
        _imageProcessor = imageProcessor,
        _uuid = uuid ?? const Uuid();

  static const String _defaultChatTitle = 'New Chat';
  static const String _likeEscapeChar = r'\';
  static const String _chatsOrderBy =
      '${ChatColumns.isPinned} DESC, ${ChatColumns.updatedAt} DESC';
  static const String _messagesOrderBy =
      '${MessageColumns.sequenceNumber} ASC, ${MessageColumns.createdAt} ASC';
  static const String _messageImagesOrderBy =
      '${MessageImageColumns.sortOrder} ASC, '
      '${MessageImageColumns.createdAt} ASC';

  final AppDatabase _appDatabase;
  final ImageProcessor _imageProcessor;
  final Uuid _uuid;

  @override
  Future<List<ChatSession>> getChats({String? searchQuery}) async {
    final String normalizedQuery = searchQuery?.trim() ?? '';

    try {
      final Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows;

      if (normalizedQuery.isEmpty) {
        rows = await db.query(
          DbTables.chats,
          orderBy: _chatsOrderBy,
        );
      } else {
        final String likePattern = '%${_escapeLikePattern(normalizedQuery)}%';
        rows = await db.rawQuery(
          'SELECT c.* '
          'FROM ${DbTables.chats} AS c '
          'WHERE c.${ChatColumns.title} LIKE ? ESCAPE \'$_likeEscapeChar\' '
          'OR EXISTS ('
          '  SELECT 1 '
          '  FROM ${DbTables.messages} AS m '
          '  WHERE m.${MessageColumns.chatId} = c.${ChatColumns.id} '
          '    AND m.${MessageColumns.content} LIKE ? ESCAPE \'$_likeEscapeChar\''
          ') '
          'ORDER BY c.${ChatColumns.isPinned} DESC, '
          'c.${ChatColumns.updatedAt} DESC',
          <Object?>[likePattern, likePattern],
        );
      }

      return rows.map(ChatSession.fromDbMap).toList(growable: false);
    } on AppDatabaseException {
      rethrow;
    } catch (error, stackTrace) {
      throw AppDatabaseException(
        'Failed to load chat history.',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<ChatSession?> getChatById(String chatId) async {
    final String normalizedId = chatId.trim();
    if (normalizedId.isEmpty) {
      return null;
    }

    try {
      final Database db = await _appDatabase.database;
      final List<Map<String, Object?>> rows = await db.query(
        DbTables.chats,
        where: '${ChatColumns.id} = ?',
        whereArgs: <Object?>[normalizedId],
        limit: 1,
      );
      if (rows.isEmpty) {
        return null;
      }
      return ChatSession.fromDbMap(rows.first);
    } on AppDatabaseException {
      rethrow;
    } catch (error, stackTrace) {
      throw AppDatabaseException(
        'Failed to load chat "$normalizedId".',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<ChatSession> createChat({
    String title = _defaultChatTitle,
    String? systemPrompt,
    double temperature = 0.7,
    String? providerId,
    String? modelId,
  }) async {
    final String normalizedTitle = title.trim().isNotEmpty
        ? title.trim()
        : _defaultChatTitle;
    final String? normalizedSystemPrompt = _normalizeNullableText(systemPrompt);
    final double normalizedTemperature = _normalizeTemperature(temperature);
    final String? normalizedProviderId = _normalizeNullableText(providerId);
    final String? normalizedModelId = _normalizeNullableText(modelId);
    final DateTime now = DateTime.now();

    final ChatSession session = ChatSession(
      id: _uuid.v4(),
      title: normalizedTitle,
      systemPrompt: normalizedSystemPrompt,
      temperature: normalizedTemperature,
      providerId: normalizedProviderId,
      modelId: normalizedModelId,
      isPinned: false,
      messageCount: 0,
      createdAt: now,
      updatedAt: now,
    );

    try {
      final Database db = await _appDatabase.database;
      await db.insert(
        DbTables.chats,
        session.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.abort,
      );
      return session;
    } on AppDatabaseException {
      rethrow;
    } catch (error, stackTrace) {
      throw AppDatabaseException(
        'Failed to create chat session.',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<ChatSession> updateChat(ChatSession session) async {
    final String normalizedId = _requireNonEmpty(session.id, 'session.id');

    return _runTransaction<ChatSession>(
      'Failed to update chat "$normalizedId".',
      (Transaction txn) async {
        final ChatSession existing = await _requireChatInTxn(txn, normalizedId);
        final String resolvedTitle = session.title.trim().isNotEmpty
            ? session.title.trim()
            : existing.title;
        final String? normalizedSystemPrompt =
            _normalizeNullableText(session.systemPrompt);
        final String? normalizedProviderId =
            _normalizeNullableText(session.providerId);
        final String? normalizedModelId =
            _normalizeNullableText(session.modelId);
        final double normalizedTemperature =
            _normalizeTemperature(session.temperature);

        final ChatSession next = existing.copyWith(
          title: resolvedTitle,
          systemPrompt: normalizedSystemPrompt,
          clearSystemPrompt: normalizedSystemPrompt == null,
          temperature: normalizedTemperature,
          providerId: normalizedProviderId,
          clearProvider: normalizedProviderId == null,
          modelId: normalizedModelId,
          clearModel: normalizedModelId == null,
          isPinned: session.isPinned,
          updatedAt: DateTime.now(),
        );

        await txn.update(
          DbTables.chats,
          next.toDbMap(),
          where: '${ChatColumns.id} = ?',
          whereArgs: <Object?>[normalizedId],
        );
        return next;
      },
    );
  }

  @override
  Future<ChatSession> renameChat({
    required String chatId,
    required String title,
  }) async {
    final String normalizedId = _requireNonEmpty(chatId, 'chatId');
    final String normalizedTitle = _requireNonEmpty(title, 'title');

    return _runTransaction<ChatSession>(
      'Failed to rename chat "$normalizedId".',
      (Transaction txn) async {
        final ChatSession existing = await _requireChatInTxn(txn, normalizedId);
        final DateTime now = DateTime.now();
        final ChatSession next = existing.copyWith(
          title: normalizedTitle,
          updatedAt: now,
        );

        await txn.update(
          DbTables.chats,
          <String, Object?>{
            ChatColumns.title: next.title,
            ChatColumns.updatedAt: now.millisecondsSinceEpoch,
          },
          where: '${ChatColumns.id} = ?',
          whereArgs: <Object?>[normalizedId],
        );
        return next;
      },
    );
  }

  @override
  Future<ChatSession> togglePinChat(String chatId) async {
    final String normalizedId = _requireNonEmpty(chatId, 'chatId');

    return _runTransaction<ChatSession>(
      'Failed to toggle pin state for chat "$normalizedId".',
      (Transaction txn) async {
        final ChatSession existing = await _requireChatInTxn(txn, normalizedId);
        final ChatSession next = existing.copyWith(
          isPinned: !existing.isPinned,
        );

        await txn.update(
          DbTables.chats,
          <String, Object?>{
            ChatColumns.isPinned: next.isPinned ? 1 : 0,
          },
          where: '${ChatColumns.id} = ?',
          whereArgs: <Object?>[normalizedId],
        );
        return next;
      },
    );
  }

  @override
  Future<ChatSession> updateChatSettings({
    required String chatId,
    String? systemPrompt,
    bool clearSystemPrompt = false,
    double? temperature,
    String? providerId,
    bool clearProvider = false,
    String? modelId,
    bool clearModel = false,
  }) async {
    final String normalizedId = _requireNonEmpty(chatId, 'chatId');
    final bool shouldClearSystemPrompt =
        clearSystemPrompt || (systemPrompt != null && systemPrompt.trim().isEmpty);
    final String? normalizedSystemPrompt =
        shouldClearSystemPrompt ? null : systemPrompt?.trim();
    final bool shouldClearProvider =
        clearProvider || (providerId != null && providerId.trim().isEmpty);
    final String? normalizedProviderId =
        shouldClearProvider ? null : providerId?.trim();
    final bool shouldClearModel =
        clearModel || (modelId != null && modelId.trim().isEmpty);
    final String? normalizedModelId =
        shouldClearModel ? null : modelId?.trim();
    final double? normalizedTemperature =
        temperature == null ? null : _normalizeTemperature(temperature);

    return _runTransaction<ChatSession>(
      'Failed to update settings for chat "$normalizedId".',
      (Transaction txn) async {
        final ChatSession existing = await _requireChatInTxn(txn, normalizedId);
        final DateTime now = DateTime.now();
        final ChatSession next = existing.copyWith(
          systemPrompt: normalizedSystemPrompt,
          clearSystemPrompt: shouldClearSystemPrompt,
          temperature: normalizedTemperature,
          providerId: normalizedProviderId,
          clearProvider: shouldClearProvider,
          modelId: normalizedModelId,
          clearModel: shouldClearModel,
          updatedAt: now,
        );

        await txn.update(
          DbTables.chats,
          <String, Object?>{
            ChatColumns.systemPrompt: next.systemPrompt,
            ChatColumns.temperature: next.temperature,
            ChatColumns.providerId: next.providerId,
            ChatColumns.modelId: next.modelId,
            ChatColumns.updatedAt: now.millisecondsSinceEpoch,
          },
          where: '${ChatColumns.id} = ?',
          whereArgs: <Object?>[normalizedId],
        );
        return next;
      },
    );
  }

  @override
  Future<void> deleteChat(String chatId) async {
    final String normalizedId = _requireNonEmpty(chatId, 'chatId');

    final List<_ImageFileRef> imageRefs =
        await _runTransaction<List<_ImageFileRef>>(
      'Failed to delete chat "$normalizedId".',
      (Transaction txn) async {
        final List<Map<String, Object?>> imageRows = await txn.rawQuery(
          'SELECT mi.${MessageImageColumns.localPath}, '
          'mi.${MessageImageColumns.thumbnailPath} '
          'FROM ${DbTables.messageImages} AS mi '
          'INNER JOIN ${DbTables.messages} AS m '
          '  ON m.${MessageColumns.id} = mi.${MessageImageColumns.messageId} '
          'WHERE m.${MessageColumns.chatId} = ?',
          <Object?>[normalizedId],
        );

        await txn.delete(
          DbTables.chats,
          where: '${ChatColumns.id} = ?',
          whereArgs: <Object?>[normalizedId],
        );

        return _extractImageFileRefs(imageRows);
      },
    );

    await _cleanupImageFiles(imageRefs);
  }

  @override
  Future<void> deleteAllChats() async {
    final List<_ImageFileRef> imageRefs =
        await _runTransaction<List<_ImageFileRef>>(
      'Failed to delete all chats.',
      (Transaction txn) async {
        final List<Map<String, Object?>> imageRows = await txn.query(
          DbTables.messageImages,
          columns: const <String>[
            MessageImageColumns.localPath,
            MessageImageColumns.thumbnailPath,
          ],
        );

        await txn.delete(DbTables.chats);

        return _extractImageFileRefs(imageRows);
      },
    );

    await _cleanupImageFiles(imageRefs);
  }

  @override
  Future<List<ChatMessage>> getMessagesForChat(String chatId) async {
    final String normalizedChatId = chatId.trim();
    if (normalizedChatId.isEmpty) {
      return const <ChatMessage>[];
    }

    try {
      final Database db = await _appDatabase.database;
      final List<Map<String, Object?>> messageRows = await db.query(
        DbTables.messages,
        where: '${MessageColumns.chatId} = ?',
        whereArgs: <Object?>[normalizedChatId],
        orderBy: _messagesOrderBy,
      );
      if (messageRows.isEmpty) {
        return const <ChatMessage>[];
      }

      final List<Map<String, Object?>> imageRows = await db.rawQuery(
        'SELECT '
        'mi.${MessageImageColumns.id}, '
        'mi.${MessageImageColumns.messageId}, '
        'mi.${MessageImageColumns.localPath}, '
        'mi.${MessageImageColumns.thumbnailPath}, '
        'mi.${MessageImageColumns.mimeType}, '
        'mi.${MessageImageColumns.sizeBytes}, '
        'mi.${MessageImageColumns.width}, '
        'mi.${MessageImageColumns.height}, '
        'mi.${MessageImageColumns.sortOrder}, '
        'mi.${MessageImageColumns.createdAt} '
        'FROM ${DbTables.messageImages} AS mi '
        'INNER JOIN ${DbTables.messages} AS m '
        '  ON m.${MessageColumns.id} = mi.${MessageImageColumns.messageId} '
        'WHERE m.${MessageColumns.chatId} = ? '
        'ORDER BY mi.${MessageImageColumns.sortOrder} ASC, '
        'mi.${MessageImageColumns.createdAt} ASC',
        <Object?>[normalizedChatId],
      );

      final Map<String, List<ChatMessageImage>> imagesByMessageId =
          <String, List<ChatMessageImage>>{};
      for (final Map<String, Object?> imageRow in imageRows) {
        final ChatMessageImage image = ChatMessageImage.fromDbMap(imageRow);
        imagesByMessageId
            .putIfAbsent(image.messageId, () => <ChatMessageImage>[])
            .add(image);
      }

      return messageRows.map((Map<String, Object?> row) {
        final String messageId = row[MessageColumns.id] as String;
        final List<ChatMessageImage>? attachedImages =
            imagesByMessageId[messageId];
        return ChatMessage.fromDbMap(
          row,
          images: attachedImages == null
              ? const <ChatMessageImage>[]
              : List<ChatMessageImage>.unmodifiable(attachedImages),
        );
      }).toList(growable: false);
    } on AppDatabaseException {
      rethrow;
    } catch (error, stackTrace) {
      throw AppDatabaseException(
        'Failed to load messages for chat "$normalizedChatId".',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<ChatMessage> appendMessage({
    required String chatId,
    required MessageRole role,
    required String content,
    List<ProcessedImageResult> images = const <ProcessedImageResult>[],
    int? tokensUsed,
    String? finishReason,
    String? errorMessage,
  }) async {
    final String normalizedChatId = _requireNonEmpty(chatId, 'chatId');
    _validateTokensUsed(tokensUsed);

    return _runTransaction<ChatMessage>(
      'Failed to append message to chat "$normalizedChatId".',
      (Transaction txn) async {
        final List<Map<String, Object?>> chatRows = await txn.query(
          DbTables.chats,
          columns: const <String>[ChatColumns.id],
          where: '${ChatColumns.id} = ?',
          whereArgs: <Object?>[normalizedChatId],
          limit: 1,
        );
        if (chatRows.isEmpty) {
          throw AppDatabaseException(
            'Cannot append message to chat "$normalizedChatId": '
            'record not found.',
          );
        }

        final List<Map<String, Object?>> seqRows = await txn.rawQuery(
          'SELECT COALESCE(MAX(${MessageColumns.sequenceNumber}), -1) + 1 '
          'AS next_sequence '
          'FROM ${DbTables.messages} '
          'WHERE ${MessageColumns.chatId} = ?',
          <Object?>[normalizedChatId],
        );
        final int nextSequenceNumber = seqRows.isEmpty
            ? 0
            : ((seqRows.first['next_sequence'] as num?)?.toInt() ?? 0);

        final DateTime now = DateTime.now();
        final String messageId = _uuid.v4();
        final List<ChatMessageImage> persistedImages = <ChatMessageImage>[];

        for (int index = 0; index < images.length; index++) {
          final ProcessedImageResult image = images[index];
          persistedImages.add(
            ChatMessageImage(
              id: _uuid.v4(),
              messageId: messageId,
              localPath: image.localPath,
              thumbnailPath: _normalizeNullableText(image.thumbnailPath),
              mimeType: image.mimeType,
              sizeBytes: image.sizeBytes < 0 ? 0 : image.sizeBytes,
              width: image.width > 0 ? image.width : null,
              height: image.height > 0 ? image.height : null,
              sortOrder: index,
              createdAt: now,
            ),
          );
        }

        final ChatMessage message = ChatMessage(
          id: messageId,
          chatId: normalizedChatId,
          role: role,
          content: content,
          images: List<ChatMessageImage>.unmodifiable(persistedImages),
          tokensUsed: tokensUsed,
          finishReason: _normalizeNullableText(finishReason),
          errorMessage: _normalizeNullableText(errorMessage),
          sequenceNumber: nextSequenceNumber,
          createdAt: now,
        );

        await txn.insert(
          DbTables.messages,
          message.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.abort,
        );

        if (persistedImages.isNotEmpty) {
          final Batch batch = txn.batch();
          for (final ChatMessageImage image in persistedImages) {
            batch.insert(
              DbTables.messageImages,
              image.toDbMap(),
              conflictAlgorithm: ConflictAlgorithm.abort,
            );
          }
          await batch.commit(noResult: true);
        }

        await txn.rawUpdate(
          'UPDATE ${DbTables.chats} '
          'SET ${ChatColumns.messageCount} = ${ChatColumns.messageCount} + 1, '
          '${ChatColumns.updatedAt} = ? '
          'WHERE ${ChatColumns.id} = ?',
          <Object?>[now.millisecondsSinceEpoch, normalizedChatId],
        );

        return message;
      },
    );
  }

  @override
  Future<ChatMessage> updateMessage({
    required String messageId,
    String? content,
    int? tokensUsed,
    String? finishReason,
    String? errorMessage,
    bool clearErrorMessage = false,
  }) async {
    final String normalizedId = _requireNonEmpty(messageId, 'messageId');
    _validateTokensUsed(tokensUsed);

    final bool shouldClearError =
        clearErrorMessage || (errorMessage != null && errorMessage.trim().isEmpty);
    final String? normalizedError =
        shouldClearError ? null : errorMessage?.trim();
    final String? normalizedFinishReason = _normalizeNullableText(finishReason);

    return _runTransaction<ChatMessage>(
      'Failed to update message "$normalizedId".',
      (Transaction txn) async {
        final List<Map<String, Object?>> messageRows = await txn.query(
          DbTables.messages,
          where: '${MessageColumns.id} = ?',
          whereArgs: <Object?>[normalizedId],
          limit: 1,
        );
        if (messageRows.isEmpty) {
          throw AppDatabaseException(
            'Cannot update message "$normalizedId": record not found.',
          );
        }

        final List<Map<String, Object?>> imageRows = await txn.query(
          DbTables.messageImages,
          where: '${MessageImageColumns.messageId} = ?',
          whereArgs: <Object?>[normalizedId],
          orderBy: _messageImagesOrderBy,
        );
        final List<ChatMessageImage> images = List<ChatMessageImage>.unmodifiable(
          imageRows.map(ChatMessageImage.fromDbMap),
        );

        final ChatMessage existing = ChatMessage.fromDbMap(
          messageRows.first,
          images: images,
        );
        final ChatMessage updated = existing.copyWith(
          content: content,
          tokensUsed: tokensUsed,
          finishReason: normalizedFinishReason,
          errorMessage: normalizedError,
          clearErrorMessage: shouldClearError,
        );

        await txn.update(
          DbTables.messages,
          <String, Object?>{
            MessageColumns.content: updated.content,
            MessageColumns.tokensUsed: updated.tokensUsed,
            MessageColumns.finishReason: updated.finishReason,
            MessageColumns.errorMessage: updated.errorMessage,
          },
          where: '${MessageColumns.id} = ?',
          whereArgs: <Object?>[normalizedId],
        );

        await txn.update(
          DbTables.chats,
          <String, Object?>{
            ChatColumns.updatedAt: DateTime.now().millisecondsSinceEpoch,
          },
          where: '${ChatColumns.id} = ?',
          whereArgs: <Object?>[existing.chatId],
        );

        return updated;
      },
    );
  }

  @override
  Future<void> deleteMessage(String messageId) async {
    final String normalizedId = _requireNonEmpty(messageId, 'messageId');

    final List<_ImageFileRef> imageRefs =
        await _runTransaction<List<_ImageFileRef>>(
      'Failed to delete message "$normalizedId".',
      (Transaction txn) async {
        final List<Map<String, Object?>> messageRows = await txn.query(
          DbTables.messages,
          columns: const <String>[MessageColumns.chatId],
          where: '${MessageColumns.id} = ?',
          whereArgs: <Object?>[normalizedId],
          limit: 1,
        );
        if (messageRows.isEmpty) {
          return const <_ImageFileRef>[];
        }

        final String chatId = messageRows.first[MessageColumns.chatId] as String;
        final List<Map<String, Object?>> imageRows = await txn.query(
          DbTables.messageImages,
          columns: const <String>[
            MessageImageColumns.localPath,
            MessageImageColumns.thumbnailPath,
          ],
          where: '${MessageImageColumns.messageId} = ?',
          whereArgs: <Object?>[normalizedId],
        );

        await txn.delete(
          DbTables.messages,
          where: '${MessageColumns.id} = ?',
          whereArgs: <Object?>[normalizedId],
        );

        await txn.rawUpdate(
          'UPDATE ${DbTables.chats} '
          'SET ${ChatColumns.messageCount} = CASE '
          '  WHEN ${ChatColumns.messageCount} > 0 '
          '  THEN ${ChatColumns.messageCount} - 1 '
          '  ELSE 0 '
          'END, '
          '${ChatColumns.updatedAt} = ? '
          'WHERE ${ChatColumns.id} = ?',
          <Object?>[DateTime.now().millisecondsSinceEpoch, chatId],
        );

        return _extractImageFileRefs(imageRows);
      },
    );

    await _cleanupImageFiles(imageRefs);
  }

  Future<T> _runTransaction<T>(
    String errorMessage,
    Future<T> Function(Transaction txn) action,
  ) {
    return _appDatabase.transaction<T>((Transaction txn) async {
      try {
        return await action(txn);
      } on AppDatabaseException {
        rethrow;
      } catch (error, stackTrace) {
        throw AppDatabaseException(
          errorMessage,
          cause: error,
          stackTrace: stackTrace,
        );
      }
    });
  }

  Future<ChatSession> _requireChatInTxn(
    Transaction txn,
    String chatId,
  ) async {
    final List<Map<String, Object?>> rows = await txn.query(
      DbTables.chats,
      where: '${ChatColumns.id} = ?',
      whereArgs: <Object?>[chatId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw AppDatabaseException(
        'Cannot find chat "$chatId": record not found.',
      );
    }
    return ChatSession.fromDbMap(rows.first);
  }

  List<_ImageFileRef> _extractImageFileRefs(
    List<Map<String, Object?>> imageRows,
  ) {
    if (imageRows.isEmpty) {
      return const <_ImageFileRef>[];
    }

    final List<_ImageFileRef> refs = <_ImageFileRef>[];
    for (final Map<String, Object?> row in imageRows) {
      final String? localPath = row[MessageImageColumns.localPath] as String?;
      if (localPath == null || localPath.trim().isEmpty) {
        continue;
      }
      refs.add(
        _ImageFileRef(
          localPath: localPath,
          thumbnailPath: row[MessageImageColumns.thumbnailPath] as String?,
        ),
      );
    }
    return refs;
  }

  Future<void> _cleanupImageFiles(List<_ImageFileRef> imageRefs) async {
    for (final _ImageFileRef imageRef in imageRefs) {
      try {
        await _imageProcessor.deleteLocalImageFiles(
          localPath: imageRef.localPath,
          thumbnailPath: imageRef.thumbnailPath,
        );
      } catch (_) {
        // Best-effort cleanup: disk I/O errors must not fail or block DB ops.
      }
    }
  }

  String _escapeLikePattern(String query) {
    return query
        .replaceAll(_likeEscapeChar, '$_likeEscapeChar$_likeEscapeChar')
        .replaceAll('%', '$_likeEscapeChar%')
        .replaceAll('_', '${_likeEscapeChar}_');
  }

  String _requireNonEmpty(String value, String fieldName) {
    final String normalized = value.trim();
    if (normalized.isEmpty) {
      throw ArgumentError('$fieldName must not be empty.', fieldName);
    }
    return normalized;
  }

  String? _normalizeNullableText(String? value) {
    if (value == null) {
      return null;
    }
    final String trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  double _normalizeTemperature(double value) {
    final double safeValue = value.isFinite ? value : 0.7;
    return safeValue.clamp(0.0, 2.0).toDouble();
  }

  void _validateTokensUsed(int? tokensUsed) {
    if (tokensUsed != null && tokensUsed < 0) {
      throw ArgumentError.value(
        tokensUsed,
        'tokensUsed',
        'tokensUsed must be non-negative.',
      );
    }
  }
}

class _ImageFileRef {
  const _ImageFileRef({
    required this.localPath,
    this.thumbnailPath,
  });

  final String localPath;
  final String? thumbnailPath;
}

/// Riverpod provider exposing the [ChatHistoryRepository] implementation.
final Provider<ChatHistoryRepository> chatHistoryRepositoryProvider =
    Provider<ChatHistoryRepository>(
  (ref) => SqliteChatHistoryRepository(
    appDatabase: ref.watch(appDatabaseProvider),
    imageProcessor: ref.watch(imageProcessorProvider),
  ),
);
