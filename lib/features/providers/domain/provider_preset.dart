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
    this.isCustomTemplate = false,
    this.initialModelIds = const <String>[],
  });

  final String id;
  final String name;
  final String baseUrl;
  final ApiFormat apiFormat;
  final String description;
  final String apiKeyHint;
  final bool requiresApiKey;
  final bool isCustomTemplate;
  final List<String> initialModelIds;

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
        other.requiresApiKey == requiresApiKey &&
        other.isCustomTemplate == isCustomTemplate &&
        listEquals(other.initialModelIds, initialModelIds);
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
        isCustomTemplate,
        Object.hashAll(initialModelIds),
      );

  @override
  String toString() {
    return 'ProviderPreset('
        'id: $id, '
        'name: $name, '
        'baseUrl: $baseUrl, '
        'apiFormat: ${apiFormat.name}, '
        'requiresApiKey: $requiresApiKey, '
        'isCustomTemplate: $isCustomTemplate, '
        'initialModelIds: $initialModelIds'
        ')';
  }
}

/// Curated provider presets used to prefill new provider forms.
abstract final class ProviderPresets {
  static const ProviderPreset openRouter = ProviderPreset(
    id: 'openrouter',
    name: 'OpenRouter',
    baseUrl: 'https://openrouter.ai/api/v1',
    apiFormat: ApiFormat.openaiCompatible,
    description: 'OpenAI Chat Completions gateway with free and paid models',
    apiKeyHint: 'sk-or-v1-...',
    requiresApiKey: true,
  );

  static const ProviderPreset gemini = ProviderPreset(
    id: 'gemini',
    name: 'Google Gemini',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
    apiFormat: ApiFormat.gemini,
    description: 'Google AI Studio / Gemini API (free tier available)',
    apiKeyHint: 'AIza...',
    requiresApiKey: true,
  );

  /// Local AgentRouter model catalog exposed by the configured agy-byom/Kilo
  /// gateway on this desktop. The URL is editable in the provider form.
  static const ProviderPreset agentRouter = ProviderPreset(
    id: 'agentrouter',
    name: 'AgentRouter (Local)',
    baseUrl: 'http://127.0.0.1:20129/v1',
    apiFormat: ApiFormat.openaiCompatible,
    description:
        'Use the local agy-byom/Kilo gateway. Enter its local Bearer key; '
        'the URL is editable if your gateway uses another port. Adds '
        'gemini-4-carbon and gemini-4-neon automatically.',
    apiKeyHint: 'Local proxy Bearer key',
    requiresApiKey: true,
    initialModelIds: <String>[
      'agentrouter/gemini-4-carbon',
      'agentrouter/gemini-4-neon',
    ],
  );

  static const ProviderPreset anthropic = ProviderPreset(
    id: 'anthropic',
    name: 'Anthropic',
    baseUrl: 'https://api.anthropic.com/v1',
    apiFormat: ApiFormat.anthropic,
    description: 'Official Anthropic Messages API (Claude models)',
    apiKeyHint: 'sk-ant-...',
    requiresApiKey: true,
  );

  static const ProviderPreset openai = ProviderPreset(
    id: 'openai',
    name: 'OpenAI',
    baseUrl: 'https://api.openai.com/v1',
    apiFormat: ApiFormat.openaiResponses,
    description: 'Official OpenAI Responses API (GPT-4.1, GPT-4o, o3, o4-mini)',
    apiKeyHint: 'sk-...',
    requiresApiKey: true,
  );

  static const ProviderPreset custom = ProviderPreset(
    id: 'custom',
    name: 'Custom',
    baseUrl: '',
    apiFormat: ApiFormat.openaiCompatible,
    description:
        'Connect any custom gateway or self-hosted server (enter URL, API type, and model)',
    apiKeyHint: 'Optional for local servers',
    requiresApiKey: false,
    isCustomTemplate: true,
  );

  /// All curated presets in display order.
  static const List<ProviderPreset> all = <ProviderPreset>[
    openRouter,
    agentRouter,
    gemini,
    anthropic,
    openai,
    custom,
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
