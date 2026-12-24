import 'dart:convert';

/// Generates ready-to-paste client configuration snippets for connecting
/// desktop tools (VS Code, Codex, OpenCode, and OpenAI-compatible CLIs/SDKs)
/// to the local BYOK AI proxy.
class ProxyClientSyncService {
  const ProxyClientSyncService();

  static const String proxyProviderId = 'byok-proxy';
  static const String proxyProviderName = 'BYOK Proxy';
  static const String proxyEnvKeyName = 'BYOK_PROXY_API_KEY';

  /// Builds a ready-to-paste `~/.codex/config.toml` snippet using the proxy's
  /// native `/v1/responses` endpoint.
  static String buildCodexConfigToml({
    required String baseUrl,
    required List<String> modelIds,
    required bool requireAuth,
  }) {
    final String defaultModel =
        modelIds.isNotEmpty ? modelIds.first : '<provider-alias/model-id>';
    final StringBuffer buffer = StringBuffer()
      ..writeln('# In ~/.codex/config.toml')
      ..writeln('model_provider = "byok_proxy"')
      ..writeln('model = "$defaultModel"')
      ..writeln()
      ..writeln('[model_providers.byok_proxy]')
      ..writeln('name = "BYOK Proxy"')
      ..writeln('base_url = "$baseUrl"')
      ..writeln('model_catalog_url = "$baseUrl/models"')
      ..writeln('wire_api = "responses"');
    if (requireAuth) {
      buffer.writeln('env_key = "$proxyEnvKeyName"');
    }
    return buffer.toString().trimRight();
  }

  /// Builds the PowerShell command to persist the proxy API key environment
  /// variable for Codex (`env_key = "BYOK_PROXY_API_KEY"`).
  static String buildCodexEnvSetupCommand({
    required String proxyKey,
    bool maskKey = false,
  }) {
    final String keyDisplay = maskKey ? '<your-proxy-key>' : proxyKey;
    return 'setx $proxyEnvKeyName "$keyDisplay"';
  }

  /// Builds a ready-to-paste provider block for OpenCode
  /// (`~/.config/opencode/opencode.json`).
  static String buildOpenCodeProviderJson({
    required String baseUrl,
    required String proxyKey,
    required List<String> modelIds,
    required bool requireAuth,
    bool maskKey = false,
  }) {
    final Map<String, Object?> modelsMap = <String, Object?>{};
    final List<String> effectiveModels = modelIds.isEmpty
        ? const <String>['<provider-alias/model-id>']
        : modelIds;
    for (final String id in effectiveModels) {
      modelsMap[id] = <String, Object?>{'name': id};
    }

    final Map<String, Object?> snippet = <String, Object?>{
      'provider': <String, Object?>{
        proxyProviderId: <String, Object?>{
          'npm': '@ai-sdk/openai-compatible',
          'name': proxyProviderName,
          'options': <String, Object?>{
            'baseURL': baseUrl,
            if (requireAuth)
              'apiKey': maskKey ? '<your-proxy-key>' : proxyKey,
          },
          'models': modelsMap,
        },
      },
    };
    return const JsonEncoder.withIndent('  ').convert(snippet);
  }

  /// Builds a generic OpenAI-compatible provider JSON block for VS Code
  /// extensions (Copilot BYOK, Cline, Roo Code, Continue, etc.).
  static String buildVsCodeProviderJson({
    required String baseUrl,
    required String proxyKey,
    required List<String> modelIds,
    required bool requireAuth,
    bool maskKey = false,
  }) {
    final Map<String, Object?> modelsMap = <String, Object?>{};
    final List<String> effectiveModels = modelIds.isEmpty
        ? const <String>['<provider-alias/model-id>']
        : modelIds;
    for (final String id in effectiveModels) {
      modelsMap[id] = <String, Object?>{'name': id};
    }

    final Map<String, Object?> snippet = <String, Object?>{
      'provider': <String, Object?>{
        proxyProviderId: <String, Object?>{
          'name': proxyProviderName,
          'npm': '@ai-sdk/openai-compatible',
          'options': <String, Object?>{
            'baseURL': baseUrl,
            if (requireAuth)
              'apiKey': maskKey ? '<your-proxy-key>' : proxyKey,
          },
          'models': modelsMap,
        },
      },
    };
    return const JsonEncoder.withIndent('  ').convert(snippet);
  }

  /// Builds copyable environment variable commands for OpenAI-compatible
  /// CLI tools and SDKs.
  static String buildEnvVarsSnippet({
    required String baseUrl,
    required String proxyKey,
    required List<String> modelIds,
    required bool requireAuth,
    bool maskKey = false,
  }) {
    final String defaultModel =
        modelIds.isNotEmpty ? modelIds.first : '<provider-alias/model-id>';
    final String keyDisplay = !requireAuth
        ? 'local-no-auth'
        : (maskKey ? '<your-proxy-key>' : proxyKey);

    final StringBuffer buffer = StringBuffer()
      ..writeln('# PowerShell')
      ..writeln('\$env:OPENAI_BASE_URL = "$baseUrl"')
      ..writeln('\$env:OPENAI_API_KEY = "$keyDisplay"')
      ..writeln('\$env:OPENAI_MODEL = "$defaultModel"')
      ..writeln()
      ..writeln('# Bash / Zsh')
      ..writeln('export OPENAI_BASE_URL="$baseUrl"')
      ..writeln('export OPENAI_API_KEY="$keyDisplay"')
      ..writeln('export OPENAI_MODEL="$defaultModel"');
    return buffer.toString().trimRight();
  }
}
