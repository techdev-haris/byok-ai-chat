import 'package:flutter/foundation.dart';

import '../database/database_schema.dart';
import 'api_format.dart';

/// Persisted configuration for an external AI provider.
///
/// Security: raw API keys are never stored on this model. [apiKeyRef] holds
/// only an opaque lookup key for `flutter_secure_storage`.
@immutable
class AiProvider {
  const AiProvider({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.apiFormat,
    required this.apiKeyRef,
    this.isDefault = false,
    required this.createdAt,
    required this.updatedAt,
  });

  /// Constructs an [AiProvider] from a SQLite row in the `providers` table.
  factory AiProvider.fromDbMap(Map<String, Object?> map) {
    return AiProvider(
      id: map[ProviderColumns.id] as String,
      name: map[ProviderColumns.name] as String,
      baseUrl: map[ProviderColumns.baseUrl] as String,
      apiFormat: ApiFormat.fromDbValue(
        map[ProviderColumns.apiFormat] as String,
      ),
      apiKeyRef: map[ProviderColumns.apiKeyRef] as String,
      isDefault: _readDbBool(map[ProviderColumns.isDefault]),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (map[ProviderColumns.createdAt] as num).toInt(),
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        (map[ProviderColumns.updatedAt] as num).toInt(),
      ),
    );
  }

  final String id;
  final String name;
  final String baseUrl;
  final ApiFormat apiFormat;
  final String apiKeyRef;
  final bool isDefault;
  final DateTime createdAt;
  final DateTime updatedAt;

  AiProvider copyWith({
    String? id,
    String? name,
    String? baseUrl,
    ApiFormat? apiFormat,
    String? apiKeyRef,
    bool? isDefault,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return AiProvider(
      id: id ?? this.id,
      name: name ?? this.name,
      baseUrl: baseUrl ?? this.baseUrl,
      apiFormat: apiFormat ?? this.apiFormat,
      apiKeyRef: apiKeyRef ?? this.apiKeyRef,
      isDefault: isDefault ?? this.isDefault,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// Serializes this provider into a SQLite-compatible column map.
  Map<String, Object?> toDbMap() {
    return <String, Object?>{
      ProviderColumns.id: id,
      ProviderColumns.name: name,
      ProviderColumns.baseUrl: baseUrl,
      ProviderColumns.apiFormat: apiFormat.dbValue,
      ProviderColumns.apiKeyRef: apiKeyRef,
      ProviderColumns.isDefault: isDefault ? 1 : 0,
      ProviderColumns.createdAt: createdAt.millisecondsSinceEpoch,
      ProviderColumns.updatedAt: updatedAt.millisecondsSinceEpoch,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is AiProvider &&
        other.id == id &&
        other.name == name &&
        other.baseUrl == baseUrl &&
        other.apiFormat == apiFormat &&
        other.apiKeyRef == apiKeyRef &&
        other.isDefault == isDefault &&
        other.createdAt == createdAt &&
        other.updatedAt == updatedAt;
  }

  @override
  int get hashCode => Object.hash(
        id,
        name,
        baseUrl,
        apiFormat,
        apiKeyRef,
        isDefault,
        createdAt,
        updatedAt,
      );

  @override
  String toString() {
    return 'AiProvider('
        'id: $id, '
        'name: $name, '
        'baseUrl: $baseUrl, '
        'apiFormat: ${apiFormat.name}, '
        'hasApiKeyRef: ${apiKeyRef.isNotEmpty}, '
        'isDefault: $isDefault, '
        'createdAt: $createdAt, '
        'updatedAt: $updatedAt'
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
