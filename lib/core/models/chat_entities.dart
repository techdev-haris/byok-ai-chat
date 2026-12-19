import 'package:flutter/foundation.dart';

import '../database/database_schema.dart';
import 'message_role.dart';

/// Persisted chat conversation metadata stored in the `chats` table.
@immutable
class ChatSession {
  const ChatSession({
    required this.id,
    required this.title,
    this.systemPrompt,
    this.temperature = 0.7,
    this.providerId,
    this.modelId,
    this.isPinned = false,
    this.messageCount = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  /// Constructs a [ChatSession] from a SQLite row in the `chats` table.
  factory ChatSession.fromDbMap(Map<String, Object?> map) {
    final Object? temperatureRaw = map[ChatColumns.temperature];
    final Object? messageCountRaw = map[ChatColumns.messageCount];
    return ChatSession(
      id: map[ChatColumns.id] as String,
      title: map[ChatColumns.title] as String,
      systemPrompt: map[ChatColumns.systemPrompt] as String?,
      temperature:
          temperatureRaw == null ? 0.7 : (temperatureRaw as num).toDouble(),
      providerId: map[ChatColumns.providerId] as String?,
      modelId: map[ChatColumns.modelId] as String?,
      isPinned: _readDbBool(map[ChatColumns.isPinned]),
      messageCount:
          messageCountRaw == null ? 0 : (messageCountRaw as num).toInt(),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (map[ChatColumns.createdAt] as num).toInt(),
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        (map[ChatColumns.updatedAt] as num).toInt(),
      ),
    );
  }

  final String id;
  final String title;
  final String? systemPrompt;
  final double temperature;
  final String? providerId;
  final String? modelId;
  final bool isPinned;
  final int messageCount;
  final DateTime createdAt;
  final DateTime updatedAt;

  ChatSession copyWith({
    String? id,
    String? title,
    String? systemPrompt,
    bool clearSystemPrompt = false,
    double? temperature,
    String? providerId,
    bool clearProvider = false,
    String? modelId,
    bool clearModel = false,
    bool? isPinned,
    int? messageCount,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return ChatSession(
      id: id ?? this.id,
      title: title ?? this.title,
      systemPrompt:
          clearSystemPrompt ? null : (systemPrompt ?? this.systemPrompt),
      temperature: temperature ?? this.temperature,
      providerId: clearProvider ? null : (providerId ?? this.providerId),
      modelId: clearModel ? null : (modelId ?? this.modelId),
      isPinned: isPinned ?? this.isPinned,
      messageCount: messageCount ?? this.messageCount,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// Serializes this session into a SQLite-compatible column map.
  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      ChatColumns.id: id,
      ChatColumns.title: title,
      ChatColumns.systemPrompt: systemPrompt,
      ChatColumns.temperature: temperature,
      ChatColumns.providerId: providerId,
      ChatColumns.modelId: modelId,
      ChatColumns.isPinned: isPinned ? 1 : 0,
      ChatColumns.messageCount: messageCount,
      ChatColumns.createdAt: createdAt.millisecondsSinceEpoch,
      ChatColumns.updatedAt: updatedAt.millisecondsSinceEpoch,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is ChatSession &&
        other.id == id &&
        other.title == title &&
        other.systemPrompt == systemPrompt &&
        other.temperature == temperature &&
        other.providerId == providerId &&
        other.modelId == modelId &&
        other.isPinned == isPinned &&
        other.messageCount == messageCount &&
        other.createdAt == createdAt &&
        other.updatedAt == updatedAt;
  }

  @override
  int get hashCode => Object.hash(
        id,
        title,
        systemPrompt,
        temperature,
        providerId,
        modelId,
        isPinned,
        messageCount,
        createdAt,
        updatedAt,
      );

  @override
  String toString() {
    return 'ChatSession('
        'id: $id, '
        'title: $title, '
        'temperature: $temperature, '
        'providerId: $providerId, '
        'modelId: $modelId, '
        'isPinned: $isPinned, '
        'messageCount: $messageCount, '
        'createdAt: $createdAt, '
        'updatedAt: $updatedAt'
        ')';
  }
}

/// Persisted image attachment metadata stored in the `message_images` table.
@immutable
class ChatMessageImage {
  const ChatMessageImage({
    required this.id,
    required this.messageId,
    required this.localPath,
    this.thumbnailPath,
    required this.mimeType,
    required this.sizeBytes,
    this.width,
    this.height,
    this.sortOrder = 0,
    required this.createdAt,
  });

  /// Constructs a [ChatMessageImage] from a SQLite row in `message_images`.
  factory ChatMessageImage.fromDbMap(Map<String, Object?> map) {
    final Object? widthRaw = map[MessageImageColumns.width];
    final Object? heightRaw = map[MessageImageColumns.height];
    final Object? sortOrderRaw = map[MessageImageColumns.sortOrder];
    return ChatMessageImage(
      id: map[MessageImageColumns.id] as String,
      messageId: map[MessageImageColumns.messageId] as String,
      localPath: map[MessageImageColumns.localPath] as String,
      thumbnailPath: map[MessageImageColumns.thumbnailPath] as String?,
      mimeType: map[MessageImageColumns.mimeType] as String,
      sizeBytes: (map[MessageImageColumns.sizeBytes] as num).toInt(),
      width: widthRaw == null ? null : (widthRaw as num).toInt(),
      height: heightRaw == null ? null : (heightRaw as num).toInt(),
      sortOrder: sortOrderRaw == null ? 0 : (sortOrderRaw as num).toInt(),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (map[MessageImageColumns.createdAt] as num).toInt(),
      ),
    );
  }

  final String id;
  final String messageId;
  final String localPath;
  final String? thumbnailPath;
  final String mimeType;
  final int sizeBytes;
  final int? width;
  final int? height;
  final int sortOrder;
  final DateTime createdAt;

  ChatMessageImage copyWith({
    String? id,
    String? messageId,
    String? localPath,
    String? thumbnailPath,
    bool clearThumbnailPath = false,
    String? mimeType,
    int? sizeBytes,
    int? width,
    bool clearWidth = false,
    int? height,
    bool clearHeight = false,
    int? sortOrder,
    DateTime? createdAt,
  }) {
    return ChatMessageImage(
      id: id ?? this.id,
      messageId: messageId ?? this.messageId,
      localPath: localPath ?? this.localPath,
      thumbnailPath:
          clearThumbnailPath ? null : (thumbnailPath ?? this.thumbnailPath),
      mimeType: mimeType ?? this.mimeType,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      width: clearWidth ? null : (width ?? this.width),
      height: clearHeight ? null : (height ?? this.height),
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  /// Serializes this image attachment into a SQLite-compatible column map.
  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      MessageImageColumns.id: id,
      MessageImageColumns.messageId: messageId,
      MessageImageColumns.localPath: localPath,
      MessageImageColumns.thumbnailPath: thumbnailPath,
      MessageImageColumns.mimeType: mimeType,
      MessageImageColumns.sizeBytes: sizeBytes,
      MessageImageColumns.width: width,
      MessageImageColumns.height: height,
      MessageImageColumns.sortOrder: sortOrder,
      MessageImageColumns.createdAt: createdAt.millisecondsSinceEpoch,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is ChatMessageImage &&
        other.id == id &&
        other.messageId == messageId &&
        other.localPath == localPath &&
        other.thumbnailPath == thumbnailPath &&
        other.mimeType == mimeType &&
        other.sizeBytes == sizeBytes &&
        other.width == width &&
        other.height == height &&
        other.sortOrder == sortOrder &&
        other.createdAt == createdAt;
  }

  @override
  int get hashCode => Object.hash(
        id,
        messageId,
        localPath,
        thumbnailPath,
        mimeType,
        sizeBytes,
        width,
        height,
        sortOrder,
        createdAt,
      );

  @override
  String toString() {
    return 'ChatMessageImage('
        'id: $id, '
        'messageId: $messageId, '
        'localPath: $localPath, '
        'thumbnailPath: $thumbnailPath, '
        'mimeType: $mimeType, '
        'sizeBytes: $sizeBytes, '
        'width: $width, '
        'height: $height, '
        'sortOrder: $sortOrder, '
        'createdAt: $createdAt'
        ')';
  }
}

/// Persisted chat message stored in the `messages` table with optional
/// in-memory [images] hydrated from `message_images`.
@immutable
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.chatId,
    required this.role,
    required this.content,
    this.images = const <ChatMessageImage>[],
    this.tokensUsed,
    this.finishReason,
    this.errorMessage,
    required this.sequenceNumber,
    required this.createdAt,
  });

  /// Constructs a [ChatMessage] from a SQLite row in the `messages` table.
  factory ChatMessage.fromDbMap(
    Map<String, Object?> map, {
    List<ChatMessageImage> images = const <ChatMessageImage>[],
  }) {
    final Object? tokensUsedRaw = map[MessageColumns.tokensUsed];
    return ChatMessage(
      id: map[MessageColumns.id] as String,
      chatId: map[MessageColumns.chatId] as String,
      role: MessageRole.fromDbValue(map[MessageColumns.role] as String),
      content: (map[MessageColumns.content] as String?) ?? '',
      images: images,
      tokensUsed:
          tokensUsedRaw == null ? null : (tokensUsedRaw as num).toInt(),
      finishReason: map[MessageColumns.finishReason] as String?,
      errorMessage: map[MessageColumns.errorMessage] as String?,
      sequenceNumber: (map[MessageColumns.sequenceNumber] as num).toInt(),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (map[MessageColumns.createdAt] as num).toInt(),
      ),
    );
  }

  final String id;
  final String chatId;
  final MessageRole role;
  final String content;
  final List<ChatMessageImage> images;
  final int? tokensUsed;
  final String? finishReason;
  final String? errorMessage;
  final int sequenceNumber;
  final DateTime createdAt;

  ChatMessage copyWith({
    String? id,
    String? chatId,
    MessageRole? role,
    String? content,
    List<ChatMessageImage>? images,
    int? tokensUsed,
    bool clearTokensUsed = false,
    String? finishReason,
    bool clearFinishReason = false,
    String? errorMessage,
    bool clearErrorMessage = false,
    int? sequenceNumber,
    DateTime? createdAt,
  }) {
    return ChatMessage(
      id: id ?? this.id,
      chatId: chatId ?? this.chatId,
      role: role ?? this.role,
      content: content ?? this.content,
      images: images ?? this.images,
      tokensUsed: clearTokensUsed ? null : (tokensUsed ?? this.tokensUsed),
      finishReason:
          clearFinishReason ? null : (finishReason ?? this.finishReason),
      errorMessage:
          clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
      sequenceNumber: sequenceNumber ?? this.sequenceNumber,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  /// Serializes this message into a SQLite-compatible column map for `messages`.
  ///
  /// Image attachments are stored separately in the `message_images` table.
  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      MessageColumns.id: id,
      MessageColumns.chatId: chatId,
      MessageColumns.role: role.dbValue,
      MessageColumns.content: content,
      MessageColumns.tokensUsed: tokensUsed,
      MessageColumns.finishReason: finishReason,
      MessageColumns.errorMessage: errorMessage,
      MessageColumns.sequenceNumber: sequenceNumber,
      MessageColumns.createdAt: createdAt.millisecondsSinceEpoch,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is ChatMessage &&
        other.id == id &&
        other.chatId == chatId &&
        other.role == role &&
        other.content == content &&
        listEquals(other.images, images) &&
        other.tokensUsed == tokensUsed &&
        other.finishReason == finishReason &&
        other.errorMessage == errorMessage &&
        other.sequenceNumber == sequenceNumber &&
        other.createdAt == createdAt;
  }

  @override
  int get hashCode => Object.hash(
        id,
        chatId,
        role,
        content,
        Object.hashAll(images),
        tokensUsed,
        finishReason,
        errorMessage,
        sequenceNumber,
        createdAt,
      );

  @override
  String toString() {
    return 'ChatMessage('
        'id: $id, '
        'chatId: $chatId, '
        'role: ${role.name}, '
        'contentLength: ${content.length}, '
        'imageCount: ${images.length}, '
        'tokensUsed: $tokensUsed, '
        'finishReason: $finishReason, '
        'errorMessage: $errorMessage, '
        'sequenceNumber: $sequenceNumber, '
        'createdAt: $createdAt'
        ')';
  }
}

bool _readDbBool(Object? value) {
  if (value is bool) {
    return value;
  }
  if (value is num) {
    return value != 0;
  }
  return false;
}
