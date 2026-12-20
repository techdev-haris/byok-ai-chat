import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database.dart';
import '../../../core/models/models.dart';
import '../../../core/network/network.dart';
import '../../../core/storage/storage.dart';
import '../../../core/theme/theme.dart';
import '../domain/provider_preset.dart';
import '../domain/providers_controller.dart';
import 'model_fetcher_screen.dart';
import 'provider_editor_screen.dart';
import 'widgets/provider_card.dart';

/// Main Custom API Provider Manager screen for viewing, testing, adding,
/// editing, and removing BYOK AI providers.
class ProviderListScreen extends ConsumerWidget {
  const ProviderListScreen({
    super.key,
    this.onOpenGetFreeKey,
  });

  final VoidCallback? onOpenGetFreeKey;

  Future<void> _openEditor(
    BuildContext context, {
    ProviderWithModels? existingProvider,
    ProviderPreset? initialPreset,
  }) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext routeContext) => ProviderEditorScreen(
          existingProvider: existingProvider,
          initialPreset: initialPreset,
        ),
      ),
    );
  }

  String _safeErrorMessage(Object error) {
    if (error is AiClientException) {
      return error.message;
    }
    if (error is AppDatabaseException) {
      return error.message;
    }
    if (error is SecureStorageException) {
      return error.message;
    }
    return 'Unable to load configured providers. Please try again.';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<ProviderWithModels>> providersAsync =
        ref.watch(providersControllerProvider);
    final List<ProviderWithModels>? loadedProviders =
        providersAsync.valueOrNull;
    final bool hasProviders =
        loadedProviders != null && loadedProviders.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: const Text('AI Providers'),
        actions: <Widget>[
          if (onOpenGetFreeKey != null)
            Tooltip(
              message: 'Get a free API key',
              child: TextButton.icon(
                onPressed: onOpenGetFreeKey,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                ),
                icon: const Icon(Icons.key_outlined, size: 18),
                label: const Text('Free key'),
              ),
            ),
          if (hasProviders)
            IconButton(
              onPressed: () async {
                await ref.read(providersControllerProvider.notifier).refresh();
              },
              tooltip: 'Refresh providers',
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: SafeArea(
        child: providersAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (Object error, StackTrace stackTrace) => _ProviderErrorView(
            message: _safeErrorMessage(error),
            onRetry: () async {
              await ref.read(providersControllerProvider.notifier).refresh();
            },
          ),
          data: (List<ProviderWithModels> providers) {
            if (providers.isEmpty) {
              return _EmptyProvidersOnboarding(
                onSelectPreset: (ProviderPreset preset) async {
                  await _openEditor(context, initialPreset: preset);
                },
                onAddProvider: () async {
                  await _openEditor(context);
                },
                onOpenGetFreeKey: onOpenGetFreeKey,
              );
            }

            return RefreshIndicator(
              onRefresh: () =>
                  ref.read(providersControllerProvider.notifier).refresh(),
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                itemCount: providers.length,
                itemBuilder: (BuildContext listContext, int index) {
                  final ProviderWithModels item = providers[index];
                  return Padding(
                    padding: EdgeInsets.only(
                      bottom: index == providers.length - 1 ? 0 : 12,
                    ),
                    child: _ProviderCardTile(
                      key: ValueKey<String>(item.provider.id),
                      item: item,
                    ),
                  );
                },
              ),
            );
          },
        ),
      ),
      floatingActionButton: hasProviders
          ? FloatingActionButton.extended(
              onPressed: () async {
                await _openEditor(context);
              },
              icon: const Icon(Icons.add),
              label: const Text('Add Provider'),
            )
          : null,
    );
  }
}

class _ProviderCardTile extends ConsumerStatefulWidget {
  const _ProviderCardTile({
    super.key,
    required this.item,
  });

  final ProviderWithModels item;

  @override
  ConsumerState<_ProviderCardTile> createState() => _ProviderCardTileState();
}

class _ProviderCardTileState extends ConsumerState<_ProviderCardTile> {
  bool _isTesting = false;
  bool _isMutating = false;
  ConnectionTestResult? _lastTestResult;
  CancelToken? _testCancelToken;

  @override
  void didUpdateWidget(covariant _ProviderCardTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.provider.baseUrl != widget.item.provider.baseUrl ||
        oldWidget.item.provider.apiFormat != widget.item.provider.apiFormat ||
        oldWidget.item.maskedApiKey != widget.item.maskedApiKey) {
      _lastTestResult = null;
    }
  }

  @override
  void dispose() {
    _testCancelToken?.cancel('Provider card disposed');
    super.dispose();
  }

  Future<void> _openModels() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext routeContext) => ModelFetcherScreen(
          providerId: widget.item.provider.id,
        ),
      ),
    );
  }

  Future<void> _openEditor() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext routeContext) => ProviderEditorScreen(
          existingProvider: widget.item,
        ),
      ),
    );
  }

  Future<void> _runConnectionTest() async {
    _testCancelToken?.cancel('Superseded by newer connection test');
    final CancelToken cancelToken = CancelToken();
    _testCancelToken = cancelToken;

    setState(() {
      _isTesting = true;
    });

    final AiProvider provider = widget.item.provider;
    ConnectionTestResult? result;

    try {
      result = await ref
          .read(providersControllerProvider.notifier)
          .testConnection(
            provider: provider,
            cancelToken: cancelToken,
          );
    } on AiClientException catch (error) {
      if (!error.isCancelled) {
        result = ConnectionTestResult(
          isSuccess: false,
          message: error.message,
          statusCode: error.statusCode,
        );
      }
    } on SecureStorageException catch (error) {
      result = ConnectionTestResult(
        isSuccess: false,
        message: error.message,
      );
    } on AppDatabaseException catch (error) {
      result = ConnectionTestResult(
        isSuccess: false,
        message: error.message,
      );
    } catch (_) {
      result = const ConnectionTestResult(
        isSuccess: false,
        message: 'Connection test failed unexpectedly.',
      );
    }

    if (!mounted || !identical(_testCancelToken, cancelToken)) {
      return;
    }

    setState(() {
      _isTesting = false;
      if (result != null) {
        _lastTestResult = result;
      }
    });

    if (result != null) {
      final String latencySuffix = result.latency != null
          ? ' (${result.latency!.inMilliseconds} ms)'
          : '';
      final String snackMessage = result.isSuccess
          ? '${provider.name}: Connected$latencySuffix'
          : '${provider.name}: ${AiClientException.sanitizeMessage(result.message)}';
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(snackMessage)));
    }
  }

  Future<void> _setAsDefault() async {
    setState(() {
      _isMutating = true;
    });

    final AiProvider provider = widget.item.provider;
    try {
      await ref
          .read(providersControllerProvider.notifier)
          .setDefaultProvider(provider.id);

      if (!mounted) {
        return;
      }
      setState(() {
        _isMutating = false;
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Set "${provider.name}" as the default provider.'),
          ),
        );
    } on AppDatabaseException catch (error) {
      _handleMutationError(error.message);
    } on SecureStorageException catch (error) {
      _handleMutationError(error.message);
    } on AiClientException catch (error) {
      _handleMutationError(error.message);
    } catch (_) {
      _handleMutationError('Unable to update default provider.');
    }
  }

  Future<void> _confirmAndDelete() async {
    final AiProvider provider = widget.item.provider;
    final int modelCount = widget.item.models.length;
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final String modelsClause = modelCount == 0
        ? ''
        : modelCount == 1
            ? ' and its 1 cached model'
            : ' and its $modelCount cached models';

    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          icon: Icon(
            Icons.delete_outline,
            color: colorScheme.error,
          ),
          title: const Text('Delete provider?'),
          content: Text(
            'Remove "${provider.name}"$modelsClause? Its API key will also be permanently deleted from secure storage.',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop<bool>(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colorScheme.error,
                foregroundColor: colorScheme.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop<bool>(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (!mounted || confirmed != true) {
      return;
    }

    _testCancelToken?.cancel('Provider deleted');
    setState(() {
      _isMutating = true;
    });

    try {
      await ref
          .read(providersControllerProvider.notifier)
          .deleteProvider(provider.id);

      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Deleted "${provider.name}".')),
        );
    } on AppDatabaseException catch (error) {
      _handleMutationError(error.message);
    } on SecureStorageException catch (error) {
      _handleMutationError(error.message);
    } on AiClientException catch (error) {
      _handleMutationError(error.message);
    } catch (_) {
      _handleMutationError('Unable to delete provider. Please try again.');
    }
  }

  void _handleMutationError(String message) {
    if (!mounted) {
      return;
    }
    setState(() {
      _isMutating = false;
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return ProviderCard(
      item: widget.item,
      isTesting: _isTesting,
      isBusy: _isMutating,
      lastTestResult: _lastTestResult,
      onDismissTestResult: () {
        setState(() {
          _lastTestResult = null;
        });
      },
      onManageModels: _openModels,
      onTestConnection: _runConnectionTest,
      onEdit: _openEditor,
      onSetDefault: _setAsDefault,
      onDelete: _confirmAndDelete,
    );
  }
}

class _EmptyProvidersOnboarding extends StatelessWidget {
  const _EmptyProvidersOnboarding({
    required this.onSelectPreset,
    required this.onAddProvider,
    this.onOpenGetFreeKey,
  });

  final ValueChanged<ProviderPreset> onSelectPreset;
  final VoidCallback onAddProvider;
  final VoidCallback? onOpenGetFreeKey;

  IconData _presetIcon(ProviderPreset preset) {
    return switch (preset.id) {
      'openrouter' => Icons.alt_route_outlined,
      'gemini' => Icons.auto_awesome_outlined,
      'anthropic' => Icons.psychology_outlined,
      'openai' => Icons.bolt_outlined,
      'custom' => Icons.tune_outlined,
      _ => Icons.dns_outlined,
    };
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final bool isDark = colorScheme.brightness == Brightness.dark;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Card(
            elevation: 0,
            margin: EdgeInsets.zero,
            color: isDark
                ? colorScheme.surfaceContainerLow
                : colorScheme.surfaceContainerLowest,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
              side: BorderSide(color: colorScheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                    ),
                    child: Icon(
                      Icons.shield_outlined,
                      size: 28,
                      color: colorScheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Connect Your First AI Provider',
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Bring your own API key or connect to a self-hosted gateway. '
                    'API keys are encrypted locally via platform Keychain/Keystore '
                    'and never leave your device except to your chosen provider.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Quick-add a preset',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      for (final ProviderPreset preset in ProviderPresets.all)
                        ActionChip(
                          avatar: Icon(_presetIcon(preset), size: 16),
                          label: Text(preset.name),
                          onPressed: () => onSelectPreset(preset),
                        ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: onAddProvider,
                      icon: const Icon(Icons.add),
                      label: const Text('Add Provider'),
                    ),
                  ),
                  if (onOpenGetFreeKey != null) ...<Widget>[
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: onOpenGetFreeKey,
                        icon: const Icon(Icons.key_outlined),
                        label: const Text('Get a free API key'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProviderErrorView extends StatelessWidget {
  const _ProviderErrorView({
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.error_outline,
                size: 48,
                color: colorScheme.error,
              ),
              const SizedBox(height: 12),
              Text(
                'Unable to load providers',
                style: theme.textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                message,
                style: theme.textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
