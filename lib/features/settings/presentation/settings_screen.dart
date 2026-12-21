import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_exception.dart';
import '../../../core/models/models.dart';
import '../../../core/theme/theme.dart';
import '../../history/domain/history_controller.dart';
import '../../providers/providers.dart';
import '../../proxy/proxy.dart';
import 'get_free_api_key_screen.dart';

/// Application settings screen for theme selection, provider management
/// navigation, BYOK security & privacy overview, and local data controls.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({
    super.key,
    this.onOpenProviders,
    this.onOpenProxy,
    this.onOpenGetFreeKey,
    this.onAllChatsCleared,
  });

  final VoidCallback? onOpenProviders;
  final VoidCallback? onOpenProxy;
  final VoidCallback? onOpenGetFreeKey;
  final VoidCallback? onAllChatsCleared;

  void _handleOpenProviders(BuildContext context) {
    final VoidCallback? callback = onOpenProviders;
    if (callback != null) {
      callback();
      return;
    }
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (BuildContext routeContext) => ProviderListScreen(
            onOpenGetFreeKey: onOpenGetFreeKey,
          ),
        ),
      ),
    );
  }

  void _handleOpenGetFreeKey(BuildContext context) {
    final VoidCallback? callback = onOpenGetFreeKey;
    if (callback != null) {
      callback();
      return;
    }
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (BuildContext routeContext) => GetFreeApiKeyScreen(
            onOpenProviders: () => _handleOpenProviders(routeContext),
          ),
        ),
      ),
    );
  }

  void _handleOpenProxy(BuildContext context) {
    final VoidCallback? callback = onOpenProxy;
    if (callback != null) {
      callback();
      return;
    }
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (BuildContext routeContext) => const LocalProxyScreen(),
        ),
      ),
    );
  }

  Future<void> _handleClearAllHistory(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('Clear all chat history?'),
          content: const Text(
            'This will permanently delete all local conversations, messages, '
            'and saved image attachments from this device. Your configured '
            'AI providers and API keys will not be affected.',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: colorScheme.error,
                foregroundColor: colorScheme.onError,
              ),
              child: const Text('Clear All'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !context.mounted) {
      return;
    }

    try {
      await ref.read(historyControllerProvider.notifier).deleteAllChats();
      onAllChatsCleared?.call();
      if (!context.mounted) {
        return;
      }
      _showSnackBar(context, 'All local chat history cleared.');
    } catch (error) {
      if (!context.mounted) {
        return;
      }
      final String message = error is AppDatabaseException
          ? error.message
          : 'Unable to clear chat history. Please try again.';
      _showSnackBar(context, message);
    }
  }

  void _showSnackBar(BuildContext context, String message) {
    final ScaffoldMessengerState? messenger =
        ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _buildProvidersSubtitle(
    AsyncValue<List<ProviderWithModels>> providersAsync,
  ) {
    final List<ProviderWithModels>? providers = providersAsync.valueOrNull;
    if (providers == null) {
      return providersAsync.hasError
          ? 'Tap to view or configure providers'
          : 'Loading providers...';
    }
    if (providers.isEmpty) {
      return 'No providers configured yet';
    }

    final String countLabel = providers.length == 1
        ? '1 configured'
        : '${providers.length} configured';
    final ProviderWithModels? defaultProvider = providers.firstWhereOrNull(
      (ProviderWithModels item) => item.provider.isDefault,
    );
    if (defaultProvider == null) {
      return countLabel;
    }
    return '$countLabel · Default: ${defaultProvider.provider.name}';
  }

  String _buildHistorySubtitle(AsyncValue<List<ChatSession>> historyAsync) {
    final List<ChatSession>? chats = historyAsync.valueOrNull;
    if (chats == null) {
      return 'Permanently delete all local conversations and images';
    }
    if (chats.isEmpty) {
      return 'No local conversations stored';
    }
    final String countLabel = chats.length == 1
        ? '1 local conversation'
        : '${chats.length} local conversations';
    return 'Delete $countLabel and attached images';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final TextTheme textTheme = theme.textTheme;
    final ThemeMode currentThemeMode = ref.watch(themeModeProvider);
    final AsyncValue<List<ProviderWithModels>> providersAsync =
        ref.watch(providersControllerProvider);
    final AsyncValue<List<ChatSession>> historyAsync =
        ref.watch(historyControllerProvider);
    final bool hasChats = historyAsync.valueOrNull?.isNotEmpty ?? true;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: <Widget>[
            const _SectionLabel(title: 'Appearance'),
            _SettingsCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Theme Mode',
                      style: textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Match your device theme or lock the app to light or dark mode.',
                      style: textTheme.bodySmall,
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<ThemeMode>(
                        showSelectedIcon: false,
                        selected: <ThemeMode>{currentThemeMode},
                        onSelectionChanged: (Set<ThemeMode> selection) {
                          if (selection.isEmpty) {
                            return;
                          }
                          ref
                              .read(themeModeProvider.notifier)
                              .setThemeMode(selection.first);
                        },
                        segments: const <ButtonSegment<ThemeMode>>[
                          ButtonSegment<ThemeMode>(
                            value: ThemeMode.system,
                            icon: Icon(Icons.brightness_auto_outlined, size: 18),
                            label: Text('System'),
                          ),
                          ButtonSegment<ThemeMode>(
                            value: ThemeMode.light,
                            icon: Icon(Icons.light_mode_outlined, size: 18),
                            label: Text('Light'),
                          ),
                          ButtonSegment<ThemeMode>(
                            value: ThemeMode.dark,
                            icon: Icon(Icons.dark_mode_outlined, size: 18),
                            label: Text('Dark'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            const _SectionLabel(title: 'AI Providers'),
            _SettingsCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  ListTile(
                    leading: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.hub_outlined,
                        color: colorScheme.onPrimaryContainer,
                      ),
                    ),
                    title: const Text('Manage AI Providers'),
                    subtitle: Text(
                      _buildProvidersSubtitle(providersAsync),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _handleOpenProviders(context),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: colorScheme.secondaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.vpn_key_outlined,
                        color: colorScheme.onSecondaryContainer,
                      ),
                    ),
                    title: const Text('Get a free API key'),
                    subtitle: const Text(
                      'Step-by-step setup for OpenRouter & Google AI Studio',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _handleOpenGetFreeKey(context),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: colorScheme.tertiaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.router_outlined,
                        color: colorScheme.onTertiaryContainer,
                      ),
                    ),
                    title: const Text('Local AI Proxy'),
                    subtitle: const Text(
                      'Use your providers in VS Code, Codex, OpenCode, or Antigravity',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _handleOpenProxy(context),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            const _SectionLabel(title: 'Security & Privacy'),
            _SettingsCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: colorScheme.secondaryContainer,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            Icons.verified_user_outlined,
                            size: 20,
                            color: colorScheme.onSecondaryContainer,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Bring Your Own Key (BYOK)',
                            style: textTheme.titleSmall,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const _PrivacyBullet(
                      icon: Icons.key_outlined,
                      title: 'Hardware-backed API key storage',
                      description:
                          'API keys are stored exclusively via '
                          'flutter_secure_storage (Android '
                          'EncryptedSharedPreferences / iOS Keychain) and are '
                          'never written to SQLite or logged.',
                    ),
                    const SizedBox(height: 10),
                    const _PrivacyBullet(
                      icon: Icons.storage_outlined,
                      title: '100% local chat history & media',
                      description:
                          'Conversations, messages, and compressed image '
                          'attachments stay strictly on your device in local '
                          'sqflite storage.',
                    ),
                    const SizedBox(height: 10),
                    const _PrivacyBullet(
                      icon: Icons.lock_outline,
                      title: 'Direct networking, zero telemetry',
                      description:
                          'Requests are sent directly from your device to '
                          'your configured AI provider endpoints with no '
                          'intermediary servers or analytics.',
                    ),
                    const SizedBox(height: 10),
                    const _PrivacyBullet(
                      icon: Icons.volunteer_activism_outlined,
                      title: 'Minimal, non-intrusive ad support',
                      description:
                          'To keep the app free, a single App Open ad may '
                          'appear once when launching the app—no banners, no '
                          'interstitials during chat, and zero tracking of '
                          'your API keys or conversations.',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            const _SectionLabel(title: 'Local Data'),
            _SettingsCard(
              child: ListTile(
                enabled: hasChats,
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: hasChats
                        ? colorScheme.errorContainer
                        : colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.delete_sweep_outlined,
                    color: hasChats
                        ? colorScheme.onErrorContainer
                        : colorScheme.onSurfaceVariant.withAlpha(140),
                  ),
                ),
                title: Text(
                  'Clear All Chat History',
                  style: textTheme.bodyLarge?.copyWith(
                    color: hasChats
                        ? colorScheme.error
                        : colorScheme.onSurfaceVariant.withAlpha(160),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(_buildHistorySubtitle(historyAsync)),
                onTap: hasChats
                    ? () {
                        unawaited(_handleClearAllHistory(context, ref));
                      }
                    : null,
              ),
            ),
            const SizedBox(height: 28),
            Center(
              child: Text(
                'BYOK AI Chat · v1.0.0',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant.withAlpha(180),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(
        title,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final bool isDark = colorScheme.brightness == Brightness.dark;

    return Material(
      color: isDark
          ? colorScheme.surfaceContainerLow
          : colorScheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

class _PrivacyBullet extends StatelessWidget {
  const _PrivacyBullet({
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            icon,
            size: 18,
            color: colorScheme.primary,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                description,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
