import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/models/models.dart';
import '../../../../core/theme/theme.dart';
import '../../../providers/domain/providers_controller.dart';

/// Callback triggered when the user selects a specific provider and model from
/// the model switcher sheet.
typedef ProviderModelSelectCallback = void Function(
  String providerId,
  String modelId,
);

/// Compact Material 3 AppBar pill button displaying the active provider and
/// model, opening a searchable modal bottom sheet grouped by provider.
class ProviderModelSwitcher extends ConsumerWidget {
  const ProviderModelSwitcher({
    super.key,
    required this.selectedProviderId,
    required this.selectedModelId,
    required this.onSelectModel,
    required this.onManageProviders,
    this.enabled = true,
  });

  final String? selectedProviderId;
  final String? selectedModelId;
  final ProviderModelSelectCallback onSelectModel;
  final VoidCallback onManageProviders;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final bool isDark = colorScheme.brightness == Brightness.dark;

    final AsyncValue<List<ProviderWithModels>> providersAsync =
        ref.watch(providersControllerProvider);
    final List<ProviderWithModels> providers =
        providersAsync.valueOrNull ?? const <ProviderWithModels>[];
    final bool isLoadingInitial =
        providersAsync.isLoading && providersAsync.valueOrNull == null;

    final ProviderWithModels? activeProvider = selectedProviderId == null
        ? null
        : providers.firstWhereOrNull(
            (ProviderWithModels entry) =>
                entry.provider.id == selectedProviderId,
          );
    final AiModel? activeModel =
        (activeProvider == null || selectedModelId == null)
            ? null
            : activeProvider.models.firstWhereOrNull(
                (AiModel model) => model.modelId == selectedModelId,
              );

    final bool hasProviders = providers.isNotEmpty;
    final String primaryTitle;
    final String secondarySubtitle;

    if (isLoadingInitial) {
      primaryTitle = 'Loading models...';
      secondarySubtitle = 'Please wait';
    } else if (!hasProviders) {
      primaryTitle = 'Add Provider';
      secondarySubtitle = 'Configure API key';
    } else if (activeModel != null) {
      primaryTitle = activeModel.displayName;
      secondarySubtitle = activeProvider!.provider.name;
    } else if (selectedModelId != null && selectedModelId!.isNotEmpty) {
      primaryTitle = selectedModelId!;
      secondarySubtitle = activeProvider?.provider.name ?? 'Select Model';
    } else {
      primaryTitle = 'Select Model';
      secondarySubtitle = activeProvider?.provider.name ?? 'Choose AI model';
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 240),
      child: Material(
        color: isDark
            ? colorScheme.surfaceContainerLow
            : colorScheme.surfaceContainerLowest,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(999),
          side: BorderSide(
            color: !hasProviders && !isLoadingInitial
                ? colorScheme.primary.withAlpha(140)
                : colorScheme.outlineVariant,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled
              ? () {
                  unawaited(_openSwitcherSheet(context));
                }
              : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (isLoadingInitial) ...<Widget>[
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 8),
                ] else if (!hasProviders) ...<Widget>[
                  Icon(
                    Icons.add_circle_outline_rounded,
                    size: 16,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        primaryTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: colorScheme.onSurface,
                          height: 1.15,
                        ),
                      ),
                      Text(
                        secondarySubtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          height: 1.15,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openSwitcherSheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (BuildContext sheetContext) {
        return _ProviderModelSwitcherSheet(
          selectedProviderId: selectedProviderId,
          selectedModelId: selectedModelId,
          onSelectModel: onSelectModel,
          onManageProviders: onManageProviders,
        );
      },
    );
  }
}

class _ProviderModelSwitcherSheet extends ConsumerStatefulWidget {
  const _ProviderModelSwitcherSheet({
    required this.selectedProviderId,
    required this.selectedModelId,
    required this.onSelectModel,
    required this.onManageProviders,
  });

  final String? selectedProviderId;
  final String? selectedModelId;
  final ProviderModelSelectCallback onSelectModel;
  final VoidCallback onManageProviders;

  @override
  ConsumerState<_ProviderModelSwitcherSheet> createState() =>
      _ProviderModelSwitcherSheetState();
}

class _ProviderModelSwitcherSheetState
    extends ConsumerState<_ProviderModelSwitcherSheet> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<_FilteredProviderGroup> _filterProviders(
    List<ProviderWithModels> providers,
  ) {
    final String normalizedQuery = _query.trim().toLowerCase();
    final List<_FilteredProviderGroup> groups = <_FilteredProviderGroup>[];

    for (final ProviderWithModels entry in providers) {
      if (normalizedQuery.isEmpty) {
        groups.add(
          _FilteredProviderGroup(
            provider: entry.provider,
            models: entry.models,
          ),
        );
        continue;
      }

      final bool providerMatches =
          entry.provider.name.toLowerCase().contains(normalizedQuery) ||
              entry.provider.apiFormat.displayName
                  .toLowerCase()
                  .contains(normalizedQuery);

      final List<AiModel> matchingModels = providerMatches
          ? entry.models
          : entry.models.where((AiModel model) {
              return model.displayName
                      .toLowerCase()
                      .contains(normalizedQuery) ||
                  model.modelId.toLowerCase().contains(normalizedQuery);
            }).toList(growable: false);

      if (matchingModels.isNotEmpty || providerMatches) {
        groups.add(
          _FilteredProviderGroup(
            provider: entry.provider,
            models: matchingModels,
          ),
        );
      }
    }

    return groups;
  }

  void _selectModel(String providerId, String modelId) {
    Navigator.of(context).pop<void>();
    widget.onSelectModel(providerId, modelId);
  }

  void _openManageProviders() {
    Navigator.of(context).pop<void>();
    widget.onManageProviders();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final double bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final AsyncValue<List<ProviderWithModels>> providersAsync =
        ref.watch(providersControllerProvider);

    final List<ProviderWithModels> allProviders =
        providersAsync.valueOrNull ?? const <ProviderWithModels>[];
    final int totalModels = allProviders.fold<int>(
      0,
      (int sum, ProviderWithModels entry) => sum + entry.models.length,
    );
    final List<_FilteredProviderGroup> filteredGroups =
        _filterProviders(allProviders);

    return FractionallySizedBox(
      heightFactor: 0.82,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          'Switch Model',
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                      if (allProviders.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.surfaceContainer,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            totalModels == 1
                                ? '1 model'
                                : '$totalModels models',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (allProviders.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _searchController,
                      onChanged: (String value) {
                        setState(() {
                          _query = value;
                        });
                      },
                      decoration: InputDecoration(
                        hintText: 'Search providers or models...',
                        prefixIcon: const Icon(Icons.search_rounded),
                        isDense: true,
                        suffixIcon: _query.isNotEmpty
                            ? IconButton(
                                tooltip: 'Clear search',
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() {
                                    _query = '';
                                  });
                                },
                                icon: const Icon(Icons.close_rounded),
                              )
                            : null,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const Divider(),
            Expanded(
              child: providersAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (Object error, StackTrace stackTrace) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.error_outline_rounded,
                          size: 40,
                          color: colorScheme.error,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Unable to load providers',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 12),
                        FilledButton.tonalIcon(
                          onPressed: () {
                            unawaited(
                              ref
                                  .read(providersControllerProvider.notifier)
                                  .refresh(),
                            );
                          },
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ),
                data: (_) {
                  if (allProviders.isEmpty) {
                    return _NoProvidersEmptyView(
                      onManageProviders: _openManageProviders,
                    );
                  }
                  if (filteredGroups.isEmpty) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              Icons.search_off_rounded,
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
                              'Try another search term or add a custom model in Provider Settings.',
                              style: theme.textTheme.bodySmall,
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 12),
                            TextButton(
                              onPressed: () {
                                _searchController.clear();
                                setState(() {
                                  _query = '';
                                });
                              },
                              child: const Text('Clear search'),
                            ),
                          ],
                        ),
                      ),
                    );
                  }

                  return ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    itemCount: filteredGroups.length,
                    itemBuilder: (BuildContext listContext, int index) {
                      final _FilteredProviderGroup group =
                          filteredGroups[index];
                      return _ProviderModelGroupSection(
                        group: group,
                        selectedProviderId: widget.selectedProviderId,
                        selectedModelId: widget.selectedModelId,
                        onSelectModel: _selectModel,
                      );
                    },
                  );
                },
              ),
            ),
            const Divider(),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: OutlinedButton.icon(
                  onPressed: _openManageProviders,
                  icon: const Icon(Icons.dns_outlined, size: 18),
                  label: const Text('Manage Providers'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilteredProviderGroup {
  const _FilteredProviderGroup({
    required this.provider,
    required this.models,
  });

  final AiProvider provider;
  final List<AiModel> models;
}

class _ProviderModelGroupSection extends StatelessWidget {
  const _ProviderModelGroupSection({
    required this.group,
    required this.selectedProviderId,
    required this.selectedModelId,
    required this.onSelectModel,
  });

  final _FilteredProviderGroup group;
  final String? selectedProviderId;
  final String? selectedModelId;
  final ProviderModelSelectCallback onSelectModel;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final AiProvider provider = group.provider;

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Row(
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          provider.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: colorScheme.onSurface,
                          ),
                        ),
                      ),
                      if (provider.isDefault) ...<Widget>[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.primaryContainer,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'Default',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colorScheme.onPrimaryContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  provider.apiFormat.displayName,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (group.models.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                border: Border.all(color: colorScheme.outlineVariant),
              ),
              child: Text(
                'No models cached for this provider yet. Open Manage Providers to fetch or add custom models.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            Column(
              children: group.models.map((AiModel model) {
                final bool isSelected = provider.id == selectedProviderId &&
                    model.modelId == selectedModelId;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _SelectableModelTile(
                    model: model,
                    isSelected: isSelected,
                    onTap: () => onSelectModel(provider.id, model.modelId),
                  ),
                );
              }).toList(growable: false),
            ),
        ],
      ),
    );
  }
}

class _SelectableModelTile extends StatelessWidget {
  const _SelectableModelTile({
    required this.model,
    required this.isSelected,
    required this.onTap,
  });

  final AiModel model;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final bool isDark = colorScheme.brightness == Brightness.dark;

    final Color backgroundColor = isSelected
        ? colorScheme.primaryContainer.withAlpha(isDark ? 115 : 165)
        : (isDark
            ? colorScheme.surfaceContainer
            : colorScheme.surfaceContainerLow);

    return Material(
      color: backgroundColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        side: BorderSide(
          color: isSelected ? colorScheme.primary : colorScheme.outlineVariant,
          width: isSelected ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            model.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: isSelected
                                  ? colorScheme.onPrimaryContainer
                                  : colorScheme.onSurface,
                            ),
                          ),
                        ),
                        if (model.supportsVision) ...<Widget>[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colorScheme.secondaryContainer,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  Icons.visibility_outlined,
                                  size: 11,
                                  color: colorScheme.onSecondaryContainer,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  'Vision',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colorScheme.onSecondaryContainer,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      model.modelId,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        color: isSelected
                            ? colorScheme.onPrimaryContainer.withAlpha(205)
                            : colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (isSelected)
                Icon(
                  Icons.check_circle_rounded,
                  size: 22,
                  color: colorScheme.primary,
                )
              else
                Icon(
                  Icons.radio_button_unchecked_rounded,
                  size: 20,
                  color: colorScheme.outline,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NoProvidersEmptyView extends StatelessWidget {
  const _NoProvidersEmptyView({required this.onManageProviders});

  final VoidCallback onManageProviders;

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
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.hub_outlined,
                size: 28,
                color: colorScheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'No AI providers configured',
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              'Add an OpenAI-Compatible, Gemini, or Anthropic provider with your own API key to start chatting.',
              style: theme.textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: onManageProviders,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Add Provider'),
            ),
          ],
        ),
      ),
    );
  }
}
