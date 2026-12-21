import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/models.dart';
import '../../../core/proxy/proxy.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/theme.dart';
import '../../providers/domain/providers_controller.dart';
import '../data/client_sync_service.dart';
import '../domain/local_proxy_controller.dart';

enum _ProxyClientTab {
  agyByom,
  codex,
  openCode,
  vsCode,
}

class LocalProxyScreen extends ConsumerStatefulWidget {
  const LocalProxyScreen({super.key});

  @override
  ConsumerState<LocalProxyScreen> createState() => _LocalProxyScreenState();
}

class _LocalProxyScreenState extends ConsumerState<LocalProxyScreen> {
  late final TextEditingController _portController;
  late final FocusNode _portFocusNode;
  bool _showKey = false;
  bool _unlockOrchestrator = true;
  bool _syncVsCode = true;
  _ProxyClientTab _selectedTab = _ProxyClientTab.agyByom;

  @override
  void initState() {
    super.initState();
    _portController = TextEditingController(text: '8765');
    _portFocusNode = FocusNode();
  }

  @override
  void dispose() {
    _portController.dispose();
    _portFocusNode.dispose();
    super.dispose();
  }

  Future<void> _copy(String value, String message) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _startProxy() async {
    await ref
        .read(localProxyControllerProvider.notifier)
        .setPort(_portController.text);
    if (!mounted || ref.read(localProxyControllerProvider).errorMessage != null) {
      return;
    }
    await ref.read(localProxyControllerProvider.notifier).start();
  }

  @override
  Widget build(BuildContext context) {
    final LocalProxyState state = ref.watch(localProxyControllerProvider);
    final AsyncValue<List<ProviderWithModels>> providersAsync =
        ref.watch(providersControllerProvider);

    if (!_portFocusNode.hasFocus && _portController.text != '${state.port}') {
      _portController.text = '${state.port}';
    }

    final List<ProviderWithModels> providers =
        providersAsync.valueOrNull ?? const <ProviderWithModels>[];
    final List<String> allModelIds = _collectModelIds(providers);
    final String endpoint = state.baseUrl;
    final String rawKey = state.proxyKey ?? '';
    final String keyDisplay = rawKey.isEmpty
        ? 'Generating secure proxy key...'
        : (_showKey ? rawKey : _maskKey(rawKey));

    final ThemeData theme = Theme.of(context);
    final TextTheme textTheme = theme.textTheme;
    final ColorScheme colors = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Local AI Proxy & Client Sync'),
        actions: <Widget>[
          TextButton.icon(
            onPressed: () {
              unawaited(context.push(AppRoutes.providers));
            },
            icon: const Icon(Icons.hub_outlined, size: 18),
            label: const Text('Providers'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
              children: <Widget>[
                _buildServerControlCard(
                  state: state,
                  endpoint: endpoint,
                  rawKey: rawKey,
                  keyDisplay: keyDisplay,
                  textTheme: textTheme,
                  colors: colors,
                ),
                const SizedBox(height: 16),
                _buildModelsCard(
                  providers: providers,
                  isLoading: providersAsync.isLoading,
                  textTheme: textTheme,
                  colors: colors,
                ),
                const SizedBox(height: 16),
                _buildClientIntegrationCard(
                  state: state,
                  endpoint: endpoint,
                  rawKey: rawKey,
                  modelIds: allModelIds,
                  textTheme: textTheme,
                  colors: colors,
                ),
                const SizedBox(height: 16),
                _buildRoutesCard(textTheme: textTheme),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildServerControlCard({
    required LocalProxyState state,
    required String endpoint,
    required String rawKey,
    required String keyDisplay,
    required TextTheme textTheme,
    required ColorScheme colors,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  state.isRunning
                      ? Icons.cloud_done_outlined
                      : Icons.cloud_off_outlined,
                  color: state.isRunning
                      ? colors.primary
                      : colors.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        state.isRunning
                            ? 'Proxy running on $endpoint'
                            : 'Proxy is stopped',
                        style: textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Loopback only (127.0.0.1). Routes OpenAI Chat, '
                        'Responses, Anthropic, and Gemini providers with tool '
                        'calling and image support.',
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (state.isLoading)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SizedBox(
                  width: 150,
                  child: TextField(
                    controller: _portController,
                    focusNode: _portFocusNode,
                    enabled: !state.isRunning,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Port',
                      hintText: '8765',
                      isDense: true,
                      prefixIcon: Icon(Icons.numbers_outlined, size: 18),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: <Widget>[
                      FilledButton.icon(
                        onPressed: state.isLoading
                            ? null
                            : () {
                                if (state.isRunning) {
                                  unawaited(
                                    ref
                                        .read(
                                          localProxyControllerProvider.notifier,
                                        )
                                        .stop(),
                                  );
                                } else {
                                  unawaited(_startProxy());
                                }
                              },
                        icon: Icon(
                          state.isRunning ? Icons.stop : Icons.play_arrow,
                        ),
                        label: Text(
                          state.isRunning ? 'Stop Proxy' : 'Start Proxy',
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: (!state.isRunning || state.isTesting)
                            ? null
                            : () {
                                unawaited(
                                  ref
                                      .read(
                                        localProxyControllerProvider.notifier,
                                      )
                                      .testProxy(),
                                );
                              },
                        icon: state.isTesting
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.network_check_outlined),
                        label: const Text('Test Proxy'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (state.errorMessage != null) ...<Widget>[
              const SizedBox(height: 12),
              _StatusBanner(
                message: state.errorMessage!,
                isSuccess: false,
              ),
            ],
            if (state.testMessage != null) ...<Widget>[
              const SizedBox(height: 12),
              _StatusBanner(
                message: state.testMessage!,
                isSuccess: state.testSucceeded ?? false,
              ),
            ],
            const SizedBox(height: 12),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: state.autoStart,
              title: const Text('Auto-start proxy when app opens'),
              subtitle: const Text(
                'Keeps your local endpoint ready for VS Code, Antigravity, '
                'Codex, and OpenCode.',
              ),
              onChanged: (bool value) {
                unawaited(
                  ref
                      .read(localProxyControllerProvider.notifier)
                      .setAutoStart(value),
                );
              },
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: state.requireAuth,
              title: const Text('Require Bearer API key'),
              subtitle: const Text(
                'Recommended. Turn off only for local tools that cannot send '
                'an API key header.',
              ),
              onChanged: (bool value) {
                unawaited(
                  ref
                      .read(localProxyControllerProvider.notifier)
                      .setRequireAuth(value),
                );
              },
            ),
            const Divider(height: 24),
            _CopyRow(
              label: 'Proxy Base URL',
              value: endpoint,
              icon: Icons.link_outlined,
              onCopy: () => _copy(endpoint, 'Proxy Base URL copied.'),
            ),
            const SizedBox(height: 8),
            _CopyRow(
              label: 'Proxy API Key',
              value: keyDisplay,
              icon: Icons.key_outlined,
              onCopy: rawKey.isEmpty
                  ? null
                  : () => _copy(rawKey, 'Proxy API key copied.'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  IconButton(
                    tooltip: _showKey ? 'Hide key' : 'Show key',
                    onPressed: () => setState(() => _showKey = !_showKey),
                    icon: Icon(
                      _showKey ? Icons.visibility_off : Icons.visibility,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Copy key',
                    onPressed: rawKey.isEmpty
                        ? null
                        : () => _copy(rawKey, 'Proxy API key copied.'),
                    icon: const Icon(Icons.copy_outlined),
                  ),
                  IconButton(
                    tooltip: 'Regenerate key',
                    onPressed: state.isLoading
                        ? null
                        : () {
                            unawaited(
                              ref
                                  .read(localProxyControllerProvider.notifier)
                                  .regenerateKey(),
                            );
                          },
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModelsCard({
    required List<ProviderWithModels> providers,
    required bool isLoading,
    required TextTheme textTheme,
    required ColorScheme colors,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.memory_outlined, color: colors.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Providers & Routed Model IDs',
                    style: textTheme.titleMedium,
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    unawaited(context.push(AppRoutes.providers));
                  },
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add / Edit'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Tap any model chip to copy its routed ID (<provider-alias>/<model-id>).',
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            if (isLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (providers.isEmpty)
              const _StatusBanner(
                message:
                    'No providers configured yet. Click "Add / Edit" to add '
                    'OpenAI Compatible, OpenAI Responses, Anthropic, or Gemini '
                    'URLs and API keys.',
                isSuccess: false,
              )
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  for (final ProviderWithModels entry in providers) ...<Widget>[
                    Row(
                      children: <Widget>[
                        Text(
                          entry.provider.name,
                          style: textTheme.titleSmall,
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: colors.secondaryContainer,
                            borderRadius: BorderRadius.circular(
                              AppTheme.radiusSmall,
                            ),
                          ),
                          child: Text(
                            entry.provider.apiFormat.displayName,
                            style: textTheme.labelSmall?.copyWith(
                              color: colors.onSecondaryContainer,
                            ),
                          ),
                        ),
                        if (entry.provider.isDefault) ...<Widget>[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colors.primaryContainer,
                              borderRadius: BorderRadius.circular(
                                AppTheme.radiusSmall,
                              ),
                            ),
                            child: Text(
                              'Default',
                              style: textTheme.labelSmall?.copyWith(
                                color: colors.onPrimaryContainer,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (entry.models.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          'No models cached yet — open Manage AI Providers and '
                          'fetch or add a model ID.',
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: <Widget>[
                            for (final AiModel model in entry.models)
                              ActionChip(
                                avatar: const Icon(
                                  Icons.copy_outlined,
                                  size: 14,
                                ),
                                label: Text(
                                  LocalAiProxyServer.namespacedModelId(
                                    entry.provider,
                                    model.modelId,
                                  ),
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 12,
                                  ),
                                ),
                                onPressed: () {
                                  final String id =
                                      LocalAiProxyServer.namespacedModelId(
                                    entry.provider,
                                    model.modelId,
                                  );
                                  unawaited(_copy(id, 'Copied $id'));
                                },
                              ),
                          ],
                        ),
                      ),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildClientIntegrationCard({
    required LocalProxyState state,
    required String endpoint,
    required String rawKey,
    required List<String> modelIds,
    required TextTheme textTheme,
    required ColorScheme colors,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Connect agy-byom, VS Code, Codex & OpenCode',
              style: textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            SegmentedButton<_ProxyClientTab>(
              segments: const <ButtonSegment<_ProxyClientTab>>[
                ButtonSegment<_ProxyClientTab>(
                  value: _ProxyClientTab.agyByom,
                  label: Text('agy-byom'),
                  icon: Icon(Icons.auto_awesome_outlined, size: 16),
                ),
                ButtonSegment<_ProxyClientTab>(
                  value: _ProxyClientTab.codex,
                  label: Text('Codex'),
                  icon: Icon(Icons.terminal_outlined, size: 16),
                ),
                ButtonSegment<_ProxyClientTab>(
                  value: _ProxyClientTab.openCode,
                  label: Text('OpenCode'),
                  icon: Icon(Icons.code_outlined, size: 16),
                ),
                ButtonSegment<_ProxyClientTab>(
                  value: _ProxyClientTab.vsCode,
                  label: Text('VS Code'),
                  icon: Icon(Icons.integration_instructions_outlined, size: 16),
                ),
              ],
              selected: <_ProxyClientTab>{_selectedTab},
              onSelectionChanged: (Set<_ProxyClientTab> selection) {
                if (selection.isNotEmpty) {
                  setState(() => _selectedTab = selection.first);
                }
              },
            ),
            const SizedBox(height: 16),
            switch (_selectedTab) {
              _ProxyClientTab.agyByom => _buildAgyByomTab(
                  state: state,
                  endpoint: endpoint,
                  rawKey: rawKey,
                  modelIds: modelIds,
                  textTheme: textTheme,
                  colors: colors,
                ),
              _ProxyClientTab.codex => _buildCodexTab(
                  state: state,
                  endpoint: endpoint,
                  rawKey: rawKey,
                  modelIds: modelIds,
                  textTheme: textTheme,
                  colors: colors,
                ),
              _ProxyClientTab.openCode => _buildOpenCodeTab(
                  state: state,
                  endpoint: endpoint,
                  rawKey: rawKey,
                  modelIds: modelIds,
                  textTheme: textTheme,
                  colors: colors,
                ),
              _ProxyClientTab.vsCode => _buildVsCodeTab(
                  state: state,
                  endpoint: endpoint,
                  rawKey: rawKey,
                  modelIds: modelIds,
                  textTheme: textTheme,
                  colors: colors,
                ),
            },
          ],
        ),
      ),
    );
  }

  Widget _buildAgyByomTab({
    required LocalProxyState state,
    required String endpoint,
    required String rawKey,
    required List<String> modelIds,
    required TextTheme textTheme,
    required ColorScheme colors,
  }) {
    final String displayCmd = ProxyClientSyncService.buildAgyByomPowerShellCommand(
      baseUrl: endpoint,
      proxyKey: rawKey,
      modelIds: modelIds,
      requireAuth: state.requireAuth,
      unlockOrchestrator: _unlockOrchestrator,
      syncVsCode: _syncVsCode,
      maskKey: !_showKey,
    );
    final String copyCmd = ProxyClientSyncService.buildAgyByomPowerShellCommand(
      baseUrl: endpoint,
      proxyKey: rawKey,
      modelIds: modelIds,
      requireAuth: state.requireAuth,
      unlockOrchestrator: _unlockOrchestrator,
      syncVsCode: _syncVsCode,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Icon(
              state.hasAgyByom
                  ? Icons.check_circle_outline
                  : Icons.info_outline,
              size: 18,
              color: state.hasAgyByom ? colors.primary : colors.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                state.hasAgyByom
                    ? 'agy-byom detected: ${state.agyByomPath}'
                    : 'agy-byom not auto-detected on PATH. You can still copy '
                        'the command below.',
                style: textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Re-detect agy-byom',
              onPressed: () {
                unawaited(
                  ref
                      .read(localProxyControllerProvider.notifier)
                      .refreshAgyByomStatus(),
                );
              },
              icon: const Icon(Icons.refresh, size: 18),
            ),
          ],
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _unlockOrchestrator,
          title: const Text('Unlock Orchestrator mode (--unlock-orchestrator)'),
          onChanged: (bool? v) {
            setState(() => _unlockOrchestrator = v ?? true);
          },
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _syncVsCode,
          title: const Text('Also sync VS Code Antigravity extension (--vscode)'),
          onChanged: (bool? v) {
            setState(() => _syncVsCode = v ?? true);
          },
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: <Widget>[
            FilledButton.icon(
              onPressed: (!state.hasAgyByom || state.isSyncing)
                  ? null
                  : () {
                      unawaited(
                        ref
                            .read(localProxyControllerProvider.notifier)
                            .syncToAgyByom(
                              unlockOrchestrator: _unlockOrchestrator,
                              syncVsCode: _syncVsCode,
                            ),
                      );
                    },
              icon: state.isSyncing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.sync_outlined),
              label: Text(
                'Sync ${modelIds.length} Model(s) to agy-byom',
              ),
            ),
            OutlinedButton.icon(
              onPressed: (!state.hasAgyByom || state.isSyncing)
                  ? null
                  : () {
                      unawaited(
                        ref
                            .read(localProxyControllerProvider.notifier)
                            .restartAntigravity(),
                      );
                    },
              icon: const Icon(Icons.restart_alt_outlined),
              label: const Text('Restart Antigravity'),
            ),
          ],
        ),
        if (state.syncMessage != null) ...<Widget>[
          const SizedBox(height: 12),
          _StatusBanner(
            message: state.syncMessage!,
            isSuccess: state.syncSucceeded ?? false,
          ),
        ],
        const SizedBox(height: 14),
        _CodeBlock(
          title: 'Manual agy-byom PowerShell Command',
          displayCode: displayCmd,
          onCopy: () => _copy(copyCmd, 'agy-byom command copied.'),
        ),
      ],
    );
  }

  Widget _buildCodexTab({
    required LocalProxyState state,
    required String endpoint,
    required String rawKey,
    required List<String> modelIds,
    required TextTheme textTheme,
    required ColorScheme colors,
  }) {
    final String toml = ProxyClientSyncService.buildCodexConfigToml(
      baseUrl: endpoint,
      modelIds: modelIds,
      requireAuth: state.requireAuth,
    );
    final String envDisplay = ProxyClientSyncService.buildCodexEnvSetupCommand(
      proxyKey: rawKey,
      maskKey: !_showKey,
    );
    final String envCopy = ProxyClientSyncService.buildCodexEnvSetupCommand(
      proxyKey: rawKey,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          'Codex uses the OpenAI Responses wire format (wire_api = "responses"). '
          'Our proxy supports /v1/responses natively for OpenAI Responses '
          'providers and translates it automatically for OpenAI Compatible, '
          'Anthropic, and Gemini providers.',
          style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        if (state.requireAuth) ...<Widget>[
          _CodeBlock(
            title: '1. Save proxy key env var (PowerShell, once)',
            displayCode: envDisplay,
            onCopy: () => _copy(envCopy, 'PowerShell setx command copied.'),
          ),
          const SizedBox(height: 12),
        ],
        _CodeBlock(
          title: state.requireAuth
              ? '2. Add to C:\\Users\\<you>\\.codex\\config.toml'
              : 'Add to C:\\Users\\<you>\\.codex\\config.toml',
          displayCode: toml,
          onCopy: () => _copy(toml, 'Codex config.toml snippet copied.'),
        ),
      ],
    );
  }

  Widget _buildOpenCodeTab({
    required LocalProxyState state,
    required String endpoint,
    required String rawKey,
    required List<String> modelIds,
    required TextTheme textTheme,
    required ColorScheme colors,
  }) {
    final String displayJson =
        ProxyClientSyncService.buildOpenCodeProviderJson(
      baseUrl: endpoint,
      proxyKey: rawKey,
      modelIds: modelIds,
      requireAuth: state.requireAuth,
      maskKey: !_showKey,
    );
    final String copyJson = ProxyClientSyncService.buildOpenCodeProviderJson(
      baseUrl: endpoint,
      proxyKey: rawKey,
      modelIds: modelIds,
      requireAuth: state.requireAuth,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          'Merge this provider block into '
          'C:\\Users\\<you>\\.config\\opencode\\opencode.json. All configured '
          'providers and models become selectable inside OpenCode.',
          style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        _CodeBlock(
          title: 'OpenCode opencode.json Provider Snippet',
          displayCode: displayJson,
          onCopy: () => _copy(copyJson, 'OpenCode JSON snippet copied.'),
        ),
      ],
    );
  }

  Widget _buildVsCodeTab({
    required LocalProxyState state,
    required String endpoint,
    required String rawKey,
    required List<String> modelIds,
    required TextTheme textTheme,
    required ColorScheme colors,
  }) {
    final String displayJson =
        ProxyClientSyncService.buildVsCodeKiloProviderJson(
      baseUrl: endpoint,
      proxyKey: rawKey,
      modelIds: modelIds,
      requireAuth: state.requireAuth,
      maskKey: !_showKey,
    );
    final String copyJson = ProxyClientSyncService.buildVsCodeKiloProviderJson(
      baseUrl: endpoint,
      proxyKey: rawKey,
      modelIds: modelIds,
      requireAuth: state.requireAuth,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          'Use in VS Code via:\n'
          '• agy-byom tab with "--vscode" enabled (for Antigravity extension).\n'
          '• VS Code Chat / Copilot BYOK, Cline, Roo Code, or Continue: select '
          '"OpenAI Compatible", Base URL "$endpoint", and paste your Proxy API Key.\n'
          '• Kilo CLI / Extension (~/.config/kilo/kilo.jsonc): merge the snippet below.',
          style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        _CodeBlock(
          title: 'VS Code / Kilo Custom Provider JSON',
          displayCode: displayJson,
          onCopy: () => _copy(copyJson, 'VS Code / Kilo JSON snippet copied.'),
        ),
      ],
    );
  }

  Widget _buildRoutesCard({required TextTheme textTheme}) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text('Supported proxy routes', style: textTheme.titleSmall),
            ),
            const _RouteLine('GET', '/health', 'Unauthenticated health check'),
            const _RouteLine('GET', '/v1/models', 'List all provider models'),
            const _RouteLine(
              'POST',
              '/v1/chat/completions',
              'OpenAI Chat Completions (pass-through + cross-format tools/vision)',
            ),
            const _RouteLine(
              'POST',
              '/v1/responses',
              'OpenAI Responses (pass-through + cross-format tools/vision)',
            ),
            const _RouteLine(
              'POST',
              '/v1/messages',
              'Anthropic Messages (pass-through + cross-format translation)',
            ),
          ],
        ),
      ),
    );
  }

  List<String> _collectModelIds(List<ProviderWithModels> providers) {
    final List<String> ids = <String>[];
    final Set<String> seen = <String>{};
    for (final ProviderWithModels entry in providers) {
      for (final AiModel model in entry.models) {
        final String raw = model.modelId.trim();
        if (raw.isEmpty) continue;
        final String namespaced =
            LocalAiProxyServer.namespacedModelId(entry.provider, raw);
        if (seen.add(namespaced)) {
          ids.add(namespaced);
        }
      }
    }
    return ids;
  }

  String _maskKey(String key) {
    if (key.length <= 12) return '••••••••••••';
    return '${key.substring(0, 6)}••••••••${key.substring(key.length - 4)}';
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({
    required this.message,
    required this.isSuccess,
  });

  final String message;
  final bool isSuccess;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final Color bg =
        isSuccess ? colors.primaryContainer : colors.errorContainer;
    final Color fg =
        isSuccess ? colors.onPrimaryContainer : colors.onErrorContainer;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            isSuccess
                ? Icons.check_circle_outline
                : Icons.error_outline_rounded,
            size: 18,
            color: fg,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: fg),
            ),
          ),
        ],
      ),
    );
  }
}

class _CodeBlock extends StatelessWidget {
  const _CodeBlock({
    required this.title,
    required this.displayCode,
    required this.onCopy,
  });

  final String title;
  final String displayCode;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withAlpha(110),
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 6, 4),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(title, style: textTheme.labelMedium),
                ),
                TextButton.icon(
                  onPressed: onCopy,
                  icon: const Icon(Icons.copy_outlined, size: 16),
                  label: const Text('Copy'),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(12),
            child: SelectableText(
              displayCode,
              style: textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
            ),
          ),
        ],
      ),
    );
  }
}

class _CopyRow extends StatelessWidget {
  const _CopyRow({
    required this.label,
    required this.value,
    required this.icon,
    required this.onCopy,
    this.trailing,
  });

  final String label;
  final String value;
  final IconData icon;
  final VoidCallback? onCopy;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(label),
      subtitle: SelectableText(
        value,
        style: const TextStyle(fontFamily: 'monospace'),
      ),
      trailing: trailing ??
          IconButton(
            tooltip: 'Copy',
            onPressed: onCopy,
            icon: const Icon(Icons.copy_outlined),
          ),
    );
  }
}

class _RouteLine extends StatelessWidget {
  const _RouteLine(this.method, this.path, this.description);

  final String method;
  final String path;
  final String description;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      leading: Text(method, style: Theme.of(context).textTheme.labelSmall),
      title: Text(path, style: const TextStyle(fontFamily: 'monospace')),
      subtitle: Text(description),
    );
  }
}
