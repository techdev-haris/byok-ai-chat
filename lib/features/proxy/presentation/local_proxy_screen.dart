import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/local_proxy_controller.dart';

class LocalProxyScreen extends ConsumerStatefulWidget {
  const LocalProxyScreen({super.key});

  @override
  ConsumerState<LocalProxyScreen> createState() => _LocalProxyScreenState();
}

class _LocalProxyScreenState extends ConsumerState<LocalProxyScreen> {
  late final TextEditingController _portController;
  late final FocusNode _portFocusNode;
  bool _showKey = false;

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
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final LocalProxyState state = ref.watch(localProxyControllerProvider);
    if (!_portFocusNode.hasFocus && _portController.text != '${state.port}') {
      _portController.text = '${state.port}';
    }
    final String endpoint = 'http://127.0.0.1:${state.port}/v1';
    final String key = state.proxyKey ?? 'Generating secure proxy key...';
    final TextTheme textTheme = Theme.of(context).textTheme;
    final ColorScheme colors = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Local AI Proxy')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: <Widget>[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Icon(
                          state.isRunning ? Icons.cloud_done_outlined : Icons.cloud_off_outlined,
                          color: state.isRunning ? colors.primary : colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            state.isRunning ? 'Proxy is running' : 'Proxy is stopped',
                            style: textTheme.titleMedium,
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
                    const SizedBox(height: 8),
                    Text(
                      'Routes configured providers through a local OpenAI-compatible endpoint. It listens on 127.0.0.1 only.',
                      style: textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                    ),
                    const SizedBox(height: 18),
                    TextField(
                      controller: _portController,
                      focusNode: _portFocusNode,
                      enabled: !state.isRunning,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Local port',
                        hintText: '8765',
                        prefixIcon: Icon(Icons.numbers_outlined),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: state.isLoading
                            ? null
                            : () => state.isRunning
                                ? ref.read(localProxyControllerProvider.notifier).stop()
                                : _startProxy(),
                        icon: Icon(state.isRunning ? Icons.stop : Icons.play_arrow),
                        label: Text(state.isRunning ? 'Stop Proxy' : 'Start Proxy'),
                      ),
                    ),
                    if (state.errorMessage != null) ...<Widget>[
                      const SizedBox(height: 12),
                      Text(
                        state.errorMessage!,
                        style: TextStyle(color: colors.error),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            _CopyRow(
              label: 'Base URL',
              value: endpoint,
              icon: Icons.link_outlined,
              onCopy: () => _copy(endpoint, 'Proxy base URL copied.'),
            ),
            const SizedBox(height: 10),
            _CopyRow(
              label: 'Proxy API key',
              value: _showKey ? key : _maskKey(key),
              icon: Icons.key_outlined,
              onCopy: state.proxyKey == null
                  ? null
                  : () => _copy(key, 'Proxy API key copied.'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  IconButton(
                    tooltip: _showKey ? 'Hide key' : 'Show key',
                    onPressed: () => setState(() => _showKey = !_showKey),
                    icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility),
                  ),
                  IconButton(
                    tooltip: 'Regenerate key',
                    onPressed: state.isLoading
                        ? null
                        : () => ref
                            .read(localProxyControllerProvider.notifier)
                            .regenerateKey(),
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            Text('Client setup', style: textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              'Use these values in VS Code, Antigravity, Codex, OpenCode, or any custom OpenAI-compatible client.',
              style: textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            SelectableText(
              'OPENAI_BASE_URL=$endpoint\nOPENAI_API_KEY=$key\nOPENAI_MODEL=<provider-alias/model-id>',
              style: textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
            ),
            const SizedBox(height: 18),
            Text('Supported proxy routes', style: textTheme.titleMedium),
            const SizedBox(height: 8),
            const _RouteLine('GET', '/v1/models', 'List provider aliases and models'),
            const _RouteLine('POST', '/v1/chat/completions', 'OpenAI Chat Completions + images'),
            const _RouteLine('POST', '/v1/responses', 'OpenAI Responses + images'),
          ],
        ),
      ),
    );
  }

  Future<void> _startProxy() async {
    await ref.read(localProxyControllerProvider.notifier).setPort(_portController.text);
    if (!mounted || ref.read(localProxyControllerProvider).errorMessage != null) return;
    await ref.read(localProxyControllerProvider.notifier).start();
  }

  String _maskKey(String key) {
    if (key.length <= 12) return '••••••••••••';
    return '${key.substring(0, 6)}••••••••${key.substring(key.length - 4)}';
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
    return Card(
      child: ListTile(
        leading: Icon(icon),
        title: Text(label),
        subtitle: SelectableText(value),
        trailing: trailing ??
            IconButton(
              tooltip: 'Copy',
              onPressed: onCopy,
              icon: const Icon(Icons.copy_outlined),
            ),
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
