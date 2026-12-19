import 'package:flutter/foundation.dart';

import '../database/database_schema.dart';

/// Persisted model catalog entry belonging to an [AiProvider].
@immutable
class AiModel {
  const AiModel({
    required this.id,
    required this.providerId,
    required this.modelId,
    required this.displayName,
    this.isCustom = false,
    this.supportsVision = false,
    this.contextWindow,
    required this.createdAt,
  });

  /// Constructs an [AiModel] from a SQLite row in `provider_models`.
  factory AiModel.fromDbMap(Map<String, Object?> map) {
    final Object? contextWindowRaw = map[ProviderModelColumns.contextWindow];
    return AiModel(
      id: map[ProviderModelColumns.id] as String,
      providerId: map[ProviderModelColumns.providerId] as String,
      modelId: map[ProviderModelColumns.modelId] as String,
      displayName: map[ProviderModelColumns.displayName] as String,
      isCustom: _readDbBool(map[ProviderModelColumns.isCustom]),
      supportsVision: _readDbBool(map[ProviderModelColumns.supportsVision]),
      contextWindow:
          contextWindowRaw == null ? null : (contextWindowRaw as num).toInt(),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (map[ProviderModelColumns.createdAt] as num).toInt(),
      ),
    );
  }

  final String id;
  final String providerId;
  final String modelId;
  final String displayName;
  final bool isCustom;
  final bool supportsVision;
  final int? contextWindow;
  final DateTime createdAt;

  AiModel copyWith({
    String? id,
    String? providerId,
    String? modelId,
    String? displayName,
    bool? isCustom,
    bool? supportsVision,
    int? contextWindow,
    bool clearContextWindow = false,
    DateTime? createdAt,
  }) {
    return AiModel(
      id: id ?? this.id,
      providerId: providerId ?? this.providerId,
      modelId: modelId ?? this.modelId,
      displayName: displayName ?? this.displayName,
      isCustom: isCustom ?? this.isCustom,
      supportsVision: supportsVision ?? this.supportsVision,
      contextWindow:
          clearContextWindow ? null : (contextWindow ?? this.contextWindow),
      createdAt: createdAt ?? this.createdAt,
    );
  }

  /// Serializes this model entry into a SQLite-compatible column map.
  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      ProviderModelColumns.id: id,
      ProviderModelColumns.providerId: providerId,
      ProviderModelColumns.modelId: modelId,
      ProviderModelColumns.displayName: displayName,
      ProviderModelColumns.isCustom: isCustom ? 1 : 0,
      ProviderModelColumns.supportsVision: supportsVision ? 1 : 0,
      ProviderModelColumns.contextWindow: contextWindow,
      ProviderModelColumns.createdAt: createdAt.millisecondsSinceEpoch,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is AiModel &&
        other.id == id &&
        other.providerId == providerId &&
        other.modelId == modelId &&
        other.displayName == displayName &&
        other.isCustom == isCustom &&
        other.supportsVision == supportsVision &&
        other.contextWindow == contextWindow &&
        other.createdAt == createdAt;
  }

  @override
  int get hashCode => Object.hash(
        id,
        providerId,
        modelId,
        displayName,
        isCustom,
        supportsVision,
        contextWindow,
        createdAt,
      );

  @override
  String toString() {
    return 'AiModel('
        'id: $id, '
        'providerId: $providerId, '
        'modelId: $modelId, '
        'displayName: $displayName, '
        'isCustom: $isCustom, '
        'supportsVision: $supportsVision, '
        'contextWindow: $contextWindow, '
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
