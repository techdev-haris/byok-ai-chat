import 'package:flutter/material.dart';

import '../../../../core/models/models.dart';
import '../../../../core/theme/theme.dart';
import '../../domain/providers_controller.dart';
import 'connection_status_banner.dart';

/// Compact Material 3 pill badge displaying an [ApiFormat] with a distinct
/// icon and adaptive color tint.
class ApiFormatBadge extends StatelessWidget {
  const ApiFormatBadge({
    super.key,
    required this.format,
  });

  final ApiFormat format;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final bool isDark = colorScheme.brightness == Brightness.dark;

    final IconData icon;
    final Color tint;

    switch (format) {
      case ApiFormat.openaiCompatible:
        icon = Icons.chat_bubble_outline;
        tint = colorScheme.primary;
      case ApiFormat.openaiResponses:
        icon = Icons.bolt_outlined;
        tint = isDark ? const Color(0xFF34D399) : const Color(0xFF059669);
      case ApiFormat.gemini:
        icon = Icons.auto_awesome_outlined;
        tint = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);
      case ApiFormat.anthropic:
        icon = Icons.psychology_outlined;
        tint = isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: tint.withAlpha(isDark ? 36 : 24),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: tint.withAlpha(isDark ? 92 : 68)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 14, color: tint),
          const SizedBox(width: 5),
          Text(
            format.displayName,
            style: theme.textTheme.labelSmall?.copyWith(
              color: tint,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

enum _ProviderMenuAction {
  edit,
  setDefault,
  delete,
}

/// Modular Material 3 card presenting a configured AI provider, its masked API
/// key status, cached model count, inline test result, and quick actions.
class ProviderCard extends StatelessWidget {
  const ProviderCard({
    super.key,
    required this.item,
    required this.onManageModels,
    required this.onTestConnection,
    required this.onEdit,
    required this.onSetDefault,
    required this.onDelete,
    this.isTesting = false,
    this.isBusy = false,
    this.lastTestResult,
    this.onDismissTestResult,
  });

  final ProviderWithModels item;
  final VoidCallback onManageModels;
  final VoidCallback onTestConnection;
  final VoidCallback onEdit;
  final VoidCallback onSetDefault;
  final VoidCallback onDelete;
  final bool isTesting;
  final bool isBusy;
  final ConnectionTestResult? lastTestResult;
  final VoidCallback? onDismissTestResult;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final bool isDark = colorScheme.brightness == Brightness.dark;
    final AiProvider provider = item.provider;

    final String modelCountLabel = switch (item.models.length) {
      0 => 'No models fetched',
      1 => '1 model',
      final int count => '$count models',
    };

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: isDark
          ? colorScheme.surfaceContainerLow
          : colorScheme.surfaceContainerLowest,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
        side: BorderSide(
          color: provider.isDefault
              ? colorScheme.primary.withAlpha(128)
              : colorScheme.outlineVariant,
          width: provider.isDefault ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        onTap: isBusy ? null : onEdit,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                provider.name,
                                style: theme.textTheme.titleMedium,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (provider.isDefault) ...<Widget>[
                              const SizedBox(width: 8),
                              _DefaultBadge(colorScheme: colorScheme),
                            ],
                          ],
                        ),
                        const SizedBox(height: 8),
                        ApiFormatBadge(format: provider.apiFormat),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  PopupMenuButton<_ProviderMenuAction>(
                    enabled: !isBusy,
                    tooltip: 'Provider actions',
                    icon: Icon(
                      Icons.more_vert,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    onSelected: (_ProviderMenuAction action) {
                      switch (action) {
                        case _ProviderMenuAction.edit:
                          onEdit();
                        case _ProviderMenuAction.setDefault:
                          onSetDefault();
                        case _ProviderMenuAction.delete:
                          onDelete();
                      }
                    },
                    itemBuilder: (BuildContext menuContext) {
                      return <PopupMenuEntry<_ProviderMenuAction>>[
                        const PopupMenuItem<_ProviderMenuAction>(
                          value: _ProviderMenuAction.edit,
                          child: Row(
                            children: <Widget>[
                              Icon(Icons.edit_outlined, size: 20),
                              SizedBox(width: 12),
                              Text('Edit'),
                            ],
                          ),
                        ),
                        if (!provider.isDefault)
                          const PopupMenuItem<_ProviderMenuAction>(
                            value: _ProviderMenuAction.setDefault,
                            child: Row(
                              children: <Widget>[
                                Icon(Icons.star_outline, size: 20),
                                SizedBox(width: 12),
                                Text('Set as Default'),
                              ],
                            ),
                          ),
                        const PopupMenuDivider(),
                        PopupMenuItem<_ProviderMenuAction>(
                          value: _ProviderMenuAction.delete,
                          child: Row(
                            children: <Widget>[
                              Icon(
                                Icons.delete_outline,
                                size: 20,
                                color: colorScheme.error,
                              ),
                              const SizedBox(width: 12),
                              Text(
                                'Delete',
                                style: TextStyle(color: colorScheme.error),
                              ),
                            ],
                          ),
                        ),
                      ];
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Icon(
                    Icons.language_outlined,
                    size: 15,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      provider.baseUrl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  _InfoPill(
                    icon: item.hasApiKey
                        ? Icons.lock_outline
                        : Icons.lock_open_outlined,
                    label: item.hasApiKey
                        ? item.maskedApiKey!
                        : 'No API key (Keyless)',
                    monospace: item.hasApiKey,
                    highlighted: item.hasApiKey,
                  ),
                  _InfoPill(
                    icon: Icons.memory_outlined,
                    label: modelCountLabel,
                    highlighted: item.models.isNotEmpty,
                  ),
                ],
              ),
              if (lastTestResult != null) ...<Widget>[
                const SizedBox(height: 12),
                ConnectionStatusBanner(
                  result: lastTestResult!,
                  onDismiss: onDismissTestResult,
                  compact: true,
                ),
              ],
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Divider(),
              ),
              Row(
                children: <Widget>[
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: isBusy ? null : onManageModels,
                      icon: const Icon(Icons.memory_outlined, size: 18),
                      label: const Text('Models'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: isTesting || isBusy ? null : onTestConnection,
                      icon: isTesting
                          ? SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: colorScheme.primary,
                              ),
                            )
                          : const Icon(Icons.network_check_outlined, size: 18),
                      label: Text(isTesting ? 'Testing...' : 'Test'),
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

class _DefaultBadge extends StatelessWidget {
  const _DefaultBadge({required this.colorScheme});

  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            Icons.star_rounded,
            size: 13,
            color: colorScheme.onPrimaryContainer,
          ),
          const SizedBox(width: 3),
          Text(
            'Default',
            style: theme.textTheme.labelSmall?.copyWith(
              color: colorScheme.onPrimaryContainer,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoPill extends StatelessWidget {
  const _InfoPill({
    required this.icon,
    required this.label,
    this.monospace = false,
    this.highlighted = false,
  });

  final IconData icon;
  final String label;
  final bool monospace;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final Color backgroundColor = highlighted
        ? colorScheme.surfaceContainerHigh.withAlpha(140)
        : colorScheme.surfaceContainerLow;
    final Color foregroundColor = highlighted
        ? colorScheme.onSurface
        : colorScheme.onSurfaceVariant;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 14, color: foregroundColor),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: foregroundColor,
                fontFamily: monospace ? 'monospace' : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
