import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database.dart';
import '../../../core/models/models.dart';
import '../../../core/network/network.dart';
import '../../../core/storage/storage.dart';
import '../../../core/theme/theme.dart';
import '../domain/providers_controller.dart';
import 'widgets/provider_card.dart';

enum _ModelFilter {
  all,
  vision,
  custom,
}

/// Dedicated model catalog manager allowing users to fetch live models from a
/// provider, search/filter by capability, and register custom model IDs.
class ModelFetcherScreen extends ConsumerStatefulWidget {
  const ModelFetcherScreen({
    super.key,
    required this.providerId,
    this.autoFetchOnOpen = false,
  });

  final String providerId;
  final bool autoFetchOnOpen;

  @override
  ConsumerState<ModelFetcherScreen> createState() => _ModelFetcherScreenState();
}

class _ModelFetcherScreenState extends ConsumerState<ModelFetcherScreen> {
  final TextEditingController _searchController = TextEditingController();

  String _searchQuery = '';
  _ModelFilter _selectedFilter = _ModelFilter.all;
  bool _isFetching = false;
  bool _hasTriggeredAutoFetch = false;
  String? _fetchError;
  CancelToken? _fetchCancelToken;

  @override
  void initState() {
    super.initState();
    if (widget.autoFetchOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _hasTriggeredAutoFetch) {
          return;
        }
        final ProviderWithModels? item =
            ref.read(providerWithModelsByIdProvider(widget.providerId));
        if (item != null) {
          _hasTriggeredAutoFetch = true;
          unawaited(_fetchModels(item.provider));
        }
      });
    }
  }

  @override
  void dispose() {
    _fetchCancelToken?.cancel('Model fetcher closed');
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _fetchModels(AiProvider provider) async {
    _fetchCancelToken?.cancel('Superseded by newer model fetch');
    final CancelToken cancelToken = CancelToken();
    _fetchCancelToken = cancelToken;

    setState(() {
      _isFetching = true;
      _fetchError = null;
    });

    try {
      final List<AiModel> syncedModels = await ref
          .read(providersControllerProvider.notifier)
          .fetchAndSyncModels(
            provider: provider,
            cancelToken: cancelToken,
          );

      if (!mounted || !identical(_fetchCancelToken, cancelToken)) {
        return;
      }

      final int fetchedCount =
          syncedModels.where((AiModel model) => !model.isCustom).length;
      final int customCount =
          syncedModels.where((AiModel model) => model.isCustom).length;
      final String fetchedLabel =
          fetchedCount == 1 ? '1 model' : '$fetchedCount models';
      final String message = customCount > 0
          ? 'Synced $fetchedLabel ($customCount custom preserved).'
          : 'Synced $fetchedLabel.';

      setState(() {
        _isFetching = false;
        _fetchError = null;
      });

      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    } on AiClientException catch (error) {
      if (error.isCancelled) {
        if (mounted && identical(_fetchCancelToken, cancelToken)) {
          setState(() => _isFetching = false);
        }
        return;
      }
      _handleFetchError(cancelToken, error.message);
    } on AppDatabaseException catch (error) {
      _handleFetchError(cancelToken, error.message);
    } on SecureStorageException catch (error) {
      _handleFetchError(cancelToken, error.message);
    } catch (_) {
      _handleFetchError(
        cancelToken,
        'Unable to fetch models right now. Please try again.',
      );
    }
  }

  void _handleFetchError(CancelToken cancelToken, String message) {
    if (!mounted || !identical(_fetchCancelToken, cancelToken)) {
      return;
    }
    final String sanitized = AiClientException.sanitizeMessage(message);
    final String safeMessage = sanitized.isNotEmpty
        ? sanitized
        : 'Unable to fetch models right now. Please try again.';

    setState(() {
      _isFetching = false;
      _fetchError = safeMessage;
    });

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(safeMessage)));
  }

  Future<void> _openAddCustomModelSheet(AiProvider provider) async {
    final AiModel? addedModel = await showModalBottomSheet<AiModel>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (BuildContext sheetContext) {
        return _AddCustomModelSheet(provider: provider);
      },
    );

    if (!mounted || addedModel == null) {
      return;
    }

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Saved custom model "${addedModel.displayName}".'),
        ),
      );
  }

  Future<void> _confirmAndDeleteModel(AiModel model) async {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          icon: Icon(
            Icons.delete_outline,
            color: colorScheme.error,
          ),
          title: const Text('Remove model?'),
          content: Text(
            'Remove "${model.displayName}" (${model.modelId}) from this provider?',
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
              child: const Text('Remove'),
            ),
          ],
        );
      },
    );

    if (!mounted || confirmed != true) {
      return;
    }

    try {
      await ref.read(providersControllerProvider.notifier).deleteModel(model.id);
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Removed "${model.displayName}".')),
        );
    } on AppDatabaseException catch (error) {
      _showSnackError(error.message);
    } on SecureStorageException catch (error) {
      _showSnackError(error.message);
    } on AiClientException catch (error) {
      _showSnackError(error.message);
    } catch (_) {
      _showSnackError('Unable to remove model. Please try again.');
    }
  }

  void _showSnackError(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  List<AiModel> _filterModels(List<AiModel> models) {
    final String query = _searchQuery.trim().toLowerCase();
    return models.where((AiModel model) {
      final bool matchesFilter = switch (_selectedFilter) {
        _ModelFilter.all => true,
        _ModelFilter.vision => model.supportsVision,
        _ModelFilter.custom => model.isCustom,
      };
      if (!matchesFilter) {
        return false;
      }
      if (query.isEmpty) {
        return true;
      }
      return model.modelId.toLowerCase().contains(query) ||
          model.displayName.toLowerCase().contains(query);
    }).toList(growable: false);
  }

  String _formatContextWindow(int tokens) {
    if (tokens >= 1000000) {
      final double millions = tokens / 1000000;
      final String formatted =
          millions.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '');
      return '${formatted}M ctx';
    }
    if (tokens >= 1000) {
      final int thousands = (tokens / 1000).round();
      return '${thousands}K ctx';
    }
    return '$tokens ctx';
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<ProviderWithModels?>(
      providerWithModelsByIdProvider(widget.providerId),
      (ProviderWithModels? previous, ProviderWithModels? next) {
        if (widget.autoFetchOnOpen && !_hasTriggeredAutoFetch && next != null) {
          _hasTriggeredAutoFetch = true;
          unawaited(_fetchModels(next.provider));
        }
      },
    );

    final AsyncValue<List<ProviderWithModels>> providersAsync =
        ref.watch(providersControllerProvider);
    final ProviderWithModels? item =
        ref.watch(providerWithModelsByIdProvider(widget.providerId));

    if (item == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Models')),
        body: providersAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (Object error, StackTrace stackTrace) => _ScreenErrorState(
            message: _safeErrorMessage(error),
            onRetry: () async {
              await ref.read(providersControllerProvider.notifier).refresh();
            },
          ),
          data: (_) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.dns_outlined,
                    size: 48,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Provider not found',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'This provider may have been removed.',
                    style: Theme.of(context).textTheme.bodyMedium,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop<void>(),
                    child: const Text('Go Back'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final AiProvider provider = item.provider;
    final List<AiModel> allModels = item.models;
    final int customCount =
        allModels.where((AiModel model) => model.isCustom).length;
    final int fetchedCount = allModels.length - customCount;
    final int visionCount =
        allModels.where((AiModel model) => model.supportsVision).length;
    final List<AiModel> filteredModels = _filterModels(allModels);

    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Models'),
      ),
      body: SafeArea(
        child: CustomScrollView(
          slivers: <Widget>[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    _ProviderSummaryHeader(
                      provider: provider,
                      totalCount: allModels.length,
                      fetchedCount: fetchedCount,
                      customCount: customCount,
                    ),
                    const SizedBox(height: 14),
                    LayoutBuilder(
                      builder: (
                        BuildContext barContext,
                        BoxConstraints constraints,
                      ) {
                        final Widget fetchButton = FilledButton.icon(
                          onPressed: _isFetching
                              ? null
                              : () async {
                                  await _fetchModels(provider);
                                },
                          icon: _isFetching
                              ? SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: colorScheme.onPrimary,
                                  ),
                                )
                              : const Icon(Icons.cloud_download_outlined),
                          label: Text(
                            _isFetching ? 'Fetching...' : 'Fetch Models',
                          ),
                        );

                        final Widget addCustomButton = OutlinedButton.icon(
                          onPressed: () async {
                            await _openAddCustomModelSheet(provider);
                          },
                          icon: const Icon(Icons.add),
                          label: const Text('Add Custom Model'),
                        );

                        if (constraints.maxWidth >= 400) {
                          return Row(
                            children: <Widget>[
                              Expanded(child: fetchButton),
                              const SizedBox(width: 10),
                              Expanded(child: addCustomButton),
                            ],
                          );
                        }

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            fetchButton,
                            const SizedBox(height: 8),
                            addCustomButton,
                          ],
                        );
                      },
                    ),
                    if (_fetchError != null) ...<Widget>[
                      const SizedBox(height: 14),
                      _FetchErrorBanner(
                        message: _fetchError!,
                        onRetry: _isFetching
                            ? null
                            : () async {
                                await _fetchModels(provider);
                              },
                        onDismiss: () {
                          setState(() {
                            _fetchError = null;
                          });
                        },
                      ),
                    ],
                    if (allModels.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 16),
                      TextField(
                        controller: _searchController,
                        onChanged: (String value) {
                          setState(() {
                            _searchQuery = value;
                          });
                        },
                        decoration: InputDecoration(
                          hintText: 'Search models by name or ID...',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: _searchQuery.isNotEmpty
                              ? IconButton(
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() {
                                      _searchQuery = '';
                                    });
                                  },
                                  tooltip: 'Clear search',
                                  icon: const Icon(Icons.close),
                                )
                              : null,
                        ),
                      ),
                      const SizedBox(height: 10),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: <Widget>[
                            FilterChip(
                              label: Text('All (${allModels.length})'),
                              selected: _selectedFilter == _ModelFilter.all,
                              onSelected: (_) {
                                setState(() {
                                  _selectedFilter = _ModelFilter.all;
                                });
                              },
                            ),
                            const SizedBox(width: 8),
                            FilterChip(
                              avatar: const Icon(
                                Icons.visibility_outlined,
                                size: 16,
                              ),
                              label: Text('Vision ($visionCount)'),
                              selected: _selectedFilter == _ModelFilter.vision,
                              onSelected: (_) {
                                setState(() {
                                  _selectedFilter = _ModelFilter.vision;
                                });
                              },
                            ),
                            const SizedBox(width: 8),
                            FilterChip(
                              avatar: const Icon(
                                Icons.tune_outlined,
                                size: 16,
                              ),
                              label: Text('Custom ($customCount)'),
                              selected: _selectedFilter == _ModelFilter.custom,
                              onSelected: (_) {
                                setState(() {
                                  _selectedFilter = _ModelFilter.custom;
                                });
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                  ],
                ),
              ),
            ),
            if (allModels.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  child: _EmptyModelsState(
                    providerName: provider.name,
                    isFetching: _isFetching,
                    onFetch: () async {
                      await _fetchModels(provider);
                    },
                    onAddCustom: () async {
                      await _openAddCustomModelSheet(provider);
                    },
                  ),
                ),
              )
            else if (filteredModels.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Icon(
                        Icons.search_off_outlined,
                        size: 40,
                        color: colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'No matching models',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Try adjusting your search query or active filter.',
                        style: theme.textTheme.bodySmall,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: () {
                          _searchController.clear();
                          setState(() {
                            _searchQuery = '';
                            _selectedFilter = _ModelFilter.all;
                          });
                        },
                        child: const Text('Clear filters'),
                      ),
                    ],
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                sliver: SliverList.separated(
                  itemCount: filteredModels.length,
                  separatorBuilder: (BuildContext context, int index) =>
                      const SizedBox(height: 10),
                  itemBuilder: (BuildContext context, int index) {
                    final AiModel model = filteredModels[index];
                    final int? contextWindow = model.contextWindow;
                    return _ModelListTile(
                      model: model,
                      contextWindowLabel:
                          contextWindow != null && contextWindow > 0
                              ? _formatContextWindow(contextWindow)
                              : null,
                      onDelete: () async {
                        await _confirmAndDeleteModel(model);
                      },
                    );
                  },
                ),
              ),
          ],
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
    return 'Unable to load provider details. Please try again.';
  }
}

class _ProviderSummaryHeader extends StatelessWidget {
  const _ProviderSummaryHeader({
    required this.provider,
    required this.totalCount,
    required this.fetchedCount,
    required this.customCount,
  });

  final AiProvider provider;
  final int totalCount;
  final int fetchedCount;
  final int customCount;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final bool isDark = colorScheme.brightness == Brightness.dark;

    final String countSummary = totalCount == 0
        ? 'No models configured'
        : '$totalCount total · $fetchedCount fetched · $customCount custom';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark
            ? colorScheme.surfaceContainerLow
            : colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  provider.name,
                  style: theme.textTheme.titleMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              ApiFormatBadge(format: provider.apiFormat),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            provider.baseUrl,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              fontFamily: 'monospace',
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Icon(
                Icons.memory_outlined,
                size: 15,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  countSummary,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colorScheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ModelListTile extends StatelessWidget {
  const _ModelListTile({
    required this.model,
    required this.contextWindowLabel,
    required this.onDelete,
  });

  final AiModel model;
  final String? contextWindowLabel;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final bool isDark = colorScheme.brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: isDark
            ? colorScheme.surfaceContainerLow
            : colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  model.displayName,
                  style: theme.textTheme.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                Text(
                  model.modelId,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                    color: colorScheme.onSurfaceVariant,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (model.supportsVision ||
                    model.isCustom ||
                    contextWindowLabel != null) ...<Widget>[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      if (model.supportsVision)
                        _ModelBadge(
                          icon: Icons.visibility_outlined,
                          label: 'Vision',
                          backgroundColor: colorScheme.secondaryContainer,
                          foregroundColor: colorScheme.onSecondaryContainer,
                        ),
                      if (model.isCustom)
                        _ModelBadge(
                          icon: Icons.tune_outlined,
                          label: 'Custom',
                          backgroundColor: colorScheme.primaryContainer,
                          foregroundColor: colorScheme.onPrimaryContainer,
                        ),
                      if (contextWindowLabel != null)
                        _ModelBadge(
                          icon: Icons.data_usage_outlined,
                          label: contextWindowLabel!,
                          backgroundColor: colorScheme.surfaceContainerHigh,
                          foregroundColor: colorScheme.onSurfaceVariant,
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            onPressed: onDelete,
            tooltip: 'Remove model',
            icon: Icon(
              Icons.delete_outline,
              size: 20,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _ModelBadge extends StatelessWidget {
  const _ModelBadge({
    required this.icon,
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final IconData icon;
  final String label;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 12, color: foregroundColor),
          const SizedBox(width: 4),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: foregroundColor,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _FetchErrorBanner extends StatelessWidget {
  const _FetchErrorBanner({
    required this.message,
    required this.onRetry,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback? onRetry;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        border: Border.all(color: colorScheme.error.withAlpha(80)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                Icons.error_outline,
                size: 20,
                color: colorScheme.error,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Model fetch failed',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: colorScheme.onErrorContainer,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      message,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onErrorContainer,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: onDismiss,
                tooltip: 'Dismiss',
                icon: Icon(
                  Icons.close,
                  size: 18,
                  color: colorScheme.onErrorContainer,
                ),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(
                  minWidth: 32,
                  minHeight: 32,
                ),
                padding: EdgeInsets.zero,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                foregroundColor: colorScheme.onErrorContainer,
                minimumSize: const Size(44, 36),
              ),
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Retry'),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyModelsState extends StatelessWidget {
  const _EmptyModelsState({
    required this.providerName,
    required this.isFetching,
    required this.onFetch,
    required this.onAddCustom,
  });

  final String providerName;
  final bool isFetching;
  final VoidCallback onFetch;
  final VoidCallback onAddCustom;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;

    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
          border: Border.all(color: colorScheme.outlineVariant),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.memory_outlined,
                size: 28,
                color: colorScheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'No models configured yet',
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Fetch available models directly from $providerName or add any custom model ID manually.',
              style: theme.textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: <Widget>[
                FilledButton.icon(
                  onPressed: isFetching ? null : onFetch,
                  icon: const Icon(Icons.cloud_download_outlined, size: 18),
                  label: const Text('Fetch Models'),
                ),
                OutlinedButton.icon(
                  onPressed: onAddCustom,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add Custom Model'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ScreenErrorState extends StatelessWidget {
  const _ScreenErrorState({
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.error_outline,
              size: 44,
              color: colorScheme.error,
            ),
            const SizedBox(height: 12),
            Text(
              'Could not load models',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              message,
              style: theme.textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

class _AddCustomModelSheet extends ConsumerStatefulWidget {
  const _AddCustomModelSheet({required this.provider});

  final AiProvider provider;

  @override
  ConsumerState<_AddCustomModelSheet> createState() =>
      _AddCustomModelSheetState();
}

class _AddCustomModelSheetState extends ConsumerState<_AddCustomModelSheet> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _modelIdController = TextEditingController();
  final TextEditingController _displayNameController = TextEditingController();
  final TextEditingController _contextWindowController =
      TextEditingController();

  bool _supportsVision = true;
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void dispose() {
    _modelIdController.dispose();
    _displayNameController.dispose();
    _contextWindowController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    if (_isSubmitting) {
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    final String modelId = _modelIdController.text.trim();
    final String displayName = _displayNameController.text.trim();
    final String contextWindowRaw = _contextWindowController.text.trim();
    final int? contextWindow =
        contextWindowRaw.isEmpty ? null : int.tryParse(contextWindowRaw);

    try {
      final AiModel created = await ref
          .read(providersControllerProvider.notifier)
          .addCustomModel(
            providerId: widget.provider.id,
            modelId: modelId,
            displayName: displayName.isEmpty ? null : displayName,
            supportsVision: _supportsVision,
            contextWindow: contextWindow,
          );

      if (!mounted) {
        return;
      }
      Navigator.of(context).pop<AiModel>(created);
    } on AppDatabaseException catch (error) {
      _setError(error.message);
    } on SecureStorageException catch (error) {
      _setError(error.message);
    } on ArgumentError catch (error) {
      _setError(
        error.message?.toString() ?? 'Please verify the model fields.',
      );
    } catch (_) {
      _setError('Unable to save custom model. Please try again.');
    }
  }

  void _setError(String message) {
    if (!mounted) {
      return;
    }
    setState(() {
      _isSubmitting = false;
      _errorMessage = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final double bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, bottomInset + 20),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Add Custom Model',
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              Text(
                'Add any model ID supported by ${widget.provider.name}. Custom models are preserved when refreshing fetched catalogs.',
                style: theme.textTheme.bodySmall,
              ),
              if (_errorMessage != null) ...<Widget>[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                  ),
                  child: Text(
                    _errorMessage!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              TextFormField(
                controller: _modelIdController,
                enabled: !_isSubmitting,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.next,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontFamily: 'monospace',
                ),
                validator: (String? value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Model ID is required.';
                  }
                  return null;
                },
                decoration: const InputDecoration(
                  labelText: 'Model ID',
                  hintText: 'e.g. deepseek/deepseek-r1 or llama3.2-vision',
                  prefixIcon: Icon(Icons.code_outlined),
                ),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _displayNameController,
                enabled: !_isSubmitting,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Display Name (Optional)',
                  hintText: 'Defaults to Model ID',
                  prefixIcon: Icon(Icons.label_outline),
                ),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _contextWindowController,
                enabled: !_isSubmitting,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                validator: (String? value) {
                  final String trimmed = (value ?? '').trim();
                  if (trimmed.isEmpty) {
                    return null;
                  }
                  final int? parsed = int.tryParse(trimmed);
                  if (parsed == null || parsed <= 0) {
                    return 'Enter a positive token count (e.g. 128000).';
                  }
                  return null;
                },
                decoration: const InputDecoration(
                  labelText: 'Context Window (Optional)',
                  hintText: 'e.g. 128000',
                  suffixText: 'tokens',
                  prefixIcon: Icon(Icons.data_usage_outlined),
                ),
              ),
              const SizedBox(height: 14),
              Container(
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                  border: Border.all(color: colorScheme.outlineVariant),
                ),
                child: SwitchListTile(
                  value: _supportsVision,
                  onChanged: _isSubmitting
                      ? null
                      : (bool value) {
                          setState(() {
                            _supportsVision = value;
                          });
                        },
                  title: const Text('Supports Vision'),
                  subtitle: const Text(
                    'Enable image attachments when chatting with this model',
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _isSubmitting
                          ? null
                          : () => Navigator.of(context).pop<void>(),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _isSubmitting ? null : _submit,
                      icon: _isSubmitting
                          ? SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: colorScheme.onPrimary,
                              ),
                            )
                          : const Icon(Icons.add),
                      label: const Text('Save Model'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
