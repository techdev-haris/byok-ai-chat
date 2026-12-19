import 'package:flutter/foundation.dart';

import '../../../core/models/models.dart';

/// Quick-fill configuration template for a common AI provider or gateway.
@immutable
class ProviderPreset {
  const ProviderPreset({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.apiFormat,
    required this.description,
    required this.apiKeyHint,
    this.requiresApiKey = true,
  });

  final String id;
  final String name;
  final String baseUrl;
  final ApiFormat apiFormat;
  final String description;
  final String apiKeyHint;
  final bool requiresApiKey;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is ProviderPreset &&
        other.id == id &&
        other.name == name &&
        other.baseUrl == baseUrl &&
        other.apiFormat == apiFormat &&
        other.description == description &&
        other.apiKeyHint == apiKeyHint &&
        other.requiresApiKey == requiresApiKey;
  }

  @override
  int get hashCode => Object.hash(
        id,
        name,
        baseUrl,
        apiFormat,
        description,
        apiKeyHint,
        requiresApiKey,
      );

  @override
  String toString() {
    return 'ProviderPreset('
        'id: $id, '
        'name: $name, '
        'baseUrl: $baseUrl, '
        'apiFormat: ${apiFormat.name}, '
        'requiresApiKey: $requiresApiKey'
        ')';
  }
}

/// Curated provider presets used to prefill new provider forms.
abstract final class ProviderPresets {
  static const ProviderPreset openai = ProviderPreset(
    id: 'openai',
    name: 'OpenAI',
    baseUrl: 'https://api.openai.com/v1',
    apiFormat: ApiFormat.openaiCompatible,
    description: 'Official OpenAI API (GPT-4o, GPT-4.1, o3, o4-mini)',
    apiKeyHint: 'sk-...',
  );

  static const ProviderPreset openRouter = ProviderPreset(
    id: 'openrouter',
    name: 'OpenRouter',
    baseUrl: 'https://openrouter.ai/api/v1',
    apiFormat: ApiFormat.openaiCompatible,
    description: 'Unified OpenAI-compatible gateway across 100+ models',
    apiKeyHint: 'sk-or-v1-...',
  );

  static const ProviderPreset gemini = ProviderPreset(
    id: 'gemini',
    name: 'Google Gemini',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
    apiFormat: ApiFormat.gemini,
    description: 'Google AI Studio / Gemini Developer API',
    apiKeyHint: 'AIza...',
  );

  static const ProviderPreset anthropic = ProviderPreset(
    id: 'anthropic',
    name: 'Anthropic',
    baseUrl: 'https://api.anthropic.com/v1',
    apiFormat: ApiFormat.anthropic,
    description: 'Official Anthropic Messages API (Claude models)',
    apiKeyHint: 'sk-ant-...',
  );

  static const ProviderPreset localGateway = ProviderPreset(
    id: 'local_gateway',
    name: 'Local / Custom Gateway',
    baseUrl: 'http://localhost:11434/v1',
    apiFormat: ApiFormat.openaiCompatible,
    description: 'Self-hosted OpenAI-compatible server (Ollama, vLLM, LM Studio)',
    apiKeyHint: 'Optional for local servers',
    requiresApiKey: false,
  );

  /// All curated presets in display order.
  static const List<ProviderPreset> all = <ProviderPreset>[
    openai,
    openRouter,
    gemini,
    anthropic,
    localGateway,
  ];

  /// Finds a preset by [id], or returns `null` if no preset matches.
  static ProviderPreset? findById(String id) {
    for (final ProviderPreset preset in all) {
      if (preset.id == id) {
        return preset;
      }
    }
    return null;
  }
}
