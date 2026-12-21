import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path/path.dart' as p;

import '../../../core/network/ai_client_exception.dart';

/// Result returned by a desktop client synchronization action.
class ProxySyncResult {
  const ProxySyncResult({
    required this.isSuccess,
    required this.message,
    this.syncedModelCount = 0,
  });

  final bool isSuccess;
  final String message;
  final int syncedModelCount;
}

/// Integrates the local BYOK AI proxy with desktop coding clients including
/// `agy-byom` (Google Antigravity + VS Code extension), Codex, OpenCode, and
/// VS Code OpenAI-compatible extensions.
class ProxyClientSyncService {
  const ProxyClientSyncService();

  static const String agyByomProviderId = 'byok-proxy';
  static const String agyByomProviderName = 'BYOK Proxy';
  static const String proxyEnvKeyName = 'BYOK_PROXY_API_KEY';

  /// Locates an installed `agy-byom` executable on desktop platforms.
  Future<String?> detectAgyByomExecutable() async {
    if (kIsWeb || !(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
      return null;
    }

    if (Platform.isWindows) {
      final String? localAppData = Platform.environment['LOCALAPPDATA'];
      final String? userProfile = Platform.environment['USERPROFILE'];
      final List<String> candidates = <String>[
        if (localAppData != null && localAppData.isNotEmpty)
          p.join(localAppData, 'agy-byom', 'bin', 'agy-byom.exe'),
        if (userProfile != null && userProfile.isNotEmpty)
          p.join(userProfile, '.local', 'bin', 'agy-byom.exe'),
      ];
      for (final String path in candidates) {
        if (await File(path).exists()) {
          return path;
        }
      }

      try {
        final ProcessResult whereResult = await Process.run(
          'where',
          const <String>['agy-byom'],
        );
        if (whereResult.exitCode == 0) {
          final List<String> lines = whereResult.stdout
              .toString()
              .split(RegExp(r'\r?\n'))
              .map((String line) => line.trim())
              .where((String line) => line.isNotEmpty)
              .toList(growable: false);
          for (final String line in lines) {
            if (await File(line).exists()) {
              return line;
            }
          }
        }
      } catch (_) {
        // Ignore PATH lookup errors and report not detected.
      }
      return null;
    }

    try {
      final ProcessResult whichResult = await Process.run(
        'which',
        const <String>['agy-byom'],
      );
      if (whichResult.exitCode == 0) {
        final String path = whichResult.stdout.toString().trim();
        if (path.isNotEmpty && await File(path).exists()) {
          return path;
        }
      }
    } catch (_) {
      // Ignore PATH lookup errors.
    }
    return null;
  }

  /// Registers the local BYOK proxy and all configured [modelIds] in `agy-byom`
  /// and runs `agy-byom sync-antigravity`.
  ///
  /// Security: passes [proxyKey] through the child process environment via
  /// `--api-key-env` rather than command-line arguments.
  Future<ProxySyncResult> syncToAgyByom({
    required String baseUrl,
    required String proxyKey,
    required List<String> modelIds,
    required bool requireAuth,
    bool unlockOrchestrator = true,
    bool syncVsCode = true,
  }) async {
    if (modelIds.isEmpty) {
      return const ProxySyncResult(
        isSuccess: false,
        message:
            'No models found. Add a provider and fetch or add at least one '
            'model first.',
      );
    }

    final String? exe = await detectAgyByomExecutable();
    if (exe == null) {
      return const ProxySyncResult(
        isSuccess: false,
        message:
            'agy-byom executable was not found on this machine. Install '
            'agy-byom first or copy the manual command below.',
      );
    }

    final List<String> addArgs = <String>[
      'add-provider',
      '--id',
      agyByomProviderId,
      '--name',
      agyByomProviderName,
      '--api',
      'openai-compatible',
      '--base-url',
      baseUrl,
      '--auth',
      requireAuth ? 'bearer' : 'none',
      if (requireAuth) ...<String>['--api-key-env', proxyEnvKeyName],
      '--model',
      modelIds.join(','),
      '--sync',
    ];

    try {
      final ProcessResult addResult = await Process.run(
        exe,
        addArgs,
        environment: requireAuth
            ? <String, String>{proxyEnvKeyName: proxyKey}
            : null,
      );

      if (addResult.exitCode != 0) {
        final String detail = _extractProcessError(addResult);
        return ProxySyncResult(
          isSuccess: false,
          message: 'agy-byom add-provider failed: $detail',
        );
      }

      final List<String> syncArgs = <String>[
        'sync-antigravity',
        '--unlock-orchestrator=${unlockOrchestrator ? 'true' : 'false'}',
        '--vscode=${syncVsCode ? 'true' : 'false'}',
      ];
      final ProcessResult syncResult = await Process.run(exe, syncArgs);
      if (syncResult.exitCode != 0) {
        final String detail = _extractProcessError(syncResult);
        return ProxySyncResult(
          isSuccess: false,
          message:
              'Provider saved in agy-byom, but sync-antigravity failed: $detail',
        );
      }

      final String targets =
          syncVsCode ? 'Antigravity + VS Code' : 'Antigravity';
      return ProxySyncResult(
        isSuccess: true,
        syncedModelCount: modelIds.length,
        message:
            'Synced ${modelIds.length} model(s) into agy-byom ($targets). '
            'Keep this proxy running and reopen Antigravity / VS Code to '
            'refresh the model picker.',
      );
    } catch (error) {
      return ProxySyncResult(
        isSuccess: false,
        message: AiClientException.sanitizeMessage(
          'Failed to run agy-byom: $error',
        ),
      );
    }
  }

  /// Runs `agy-byom restart-antigravity --yes` so Antigravity reloads synced
  /// BYOM models.
  Future<ProxySyncResult> restartAntigravity() async {
    final String? exe = await detectAgyByomExecutable();
    if (exe == null) {
      return const ProxySyncResult(
        isSuccess: false,
        message: 'agy-byom executable was not found on this machine.',
      );
    }

    try {
      final ProcessResult result = await Process.run(
        exe,
        const <String>['restart-antigravity', '--yes'],
      );
      if (result.exitCode != 0) {
        return ProxySyncResult(
          isSuccess: false,
          message:
              'Could not restart Antigravity: ${_extractProcessError(result)}',
        );
      }
      return const ProxySyncResult(
        isSuccess: true,
        message: 'Antigravity restarted and model catalog refreshed.',
      );
    } catch (error) {
      return ProxySyncResult(
        isSuccess: false,
        message: AiClientException.sanitizeMessage(
          'Failed to restart Antigravity: $error',
        ),
      );
    }
  }

  /// Builds copyable PowerShell commands to register this proxy in `agy-byom`.
  static String buildAgyByomPowerShellCommand({
    required String baseUrl,
    required String proxyKey,
    required List<String> modelIds,
    required bool requireAuth,
    required bool unlockOrchestrator,
    required bool syncVsCode,
    bool maskKey = false,
  }) {
    final String joinedModels =
        modelIds.isEmpty ? '<provider-alias/model-id>' : modelIds.join(',');
    final String keyDisplay = maskKey ? '<your-proxy-key>' : proxyKey;
    final StringBuffer buffer = StringBuffer();
    if (requireAuth) {
      buffer.writeln('\$env:$proxyEnvKeyName = "$keyDisplay"');
    }
    buffer.write(
      'agy-byom add-provider --id $agyByomProviderId '
      '--name "$agyByomProviderName" '
      '--api openai-compatible '
      '--base-url "$baseUrl" '
      '--auth ${requireAuth ? 'bearer' : 'none'} ',
    );
    if (requireAuth) {
      buffer.write('--api-key-env $proxyEnvKeyName ');
    }
    buffer.writeln('--model "$joinedModels" --sync');
    buffer.write(
      'agy-byom sync-antigravity '
      '--unlock-orchestrator=${unlockOrchestrator ? 'true' : 'false'} '
      '--vscode=${syncVsCode ? 'true' : 'false'}',
    );
    return buffer.toString();
  }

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
      ..writeln('# In C:\\Users\\<you>\\.codex\\config.toml')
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
        agyByomProviderId: <String, Object?>{
          'npm': '@ai-sdk/openai-compatible',
          'name': agyByomProviderName,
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

  /// Builds a ready-to-paste provider block for VS Code Kilo / OpenAI-compatible
  /// extensions (`~/.config/kilo/kilo.jsonc`).
  static String buildVsCodeKiloProviderJson({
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
        agyByomProviderId: <String, Object?>{
          'name': agyByomProviderName,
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

  String _extractProcessError(ProcessResult result) {
    final String stderrText = result.stderr.toString().trim();
    final String stdoutText = result.stdout.toString().trim();
    final String combined = stderrText.isNotEmpty ? stderrText : stdoutText;
    if (combined.isEmpty) {
      return 'exit code ${result.exitCode}';
    }
    return AiClientException.sanitizeMessage(combined);
  }
}
