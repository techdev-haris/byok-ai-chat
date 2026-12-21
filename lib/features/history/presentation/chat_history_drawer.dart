import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/database/database_exception.dart';
import '../../../core/models/models.dart';
import '../../../core/theme/theme.dart';
import '../../providers/domain/providers_controller.dart';
import '../domain/history_controller.dart';

enum _ChatMenuAction {
  togglePin,
  rename,
  delete,
}

/// Material 3 navigation drawer displaying local chat history, debounced
/// search, pinned chats, chat management actions, and quick navigation links.
class ChatHistoryDrawer extends ConsumerStatefulWidget {
  const ChatHistoryDrawer({
    super.key,
    required this.activeChatId,
    required this.onNewChat,
    required this.onSelectChat,
    required this.onChatDeleted,
    required this.onOpenProviders,
    required this.onOpenSettings,
    this.onOpenProxy,
    this.isProxyRunning = false,
    this.onOpenGetFreeKey,
  });

  final String? activeChatId;
  final VoidCallback onNewChat;
  final ValueChanged<String> onSelectChat;
  final ValueChanged<String> onChatDeleted;
  final VoidCallback onOpenProviders;
  final VoidCallback onOpenSettings;
  final VoidCallback? onOpenProxy;
  final bool isProxyRunning;
  final VoidCallback? onOpenGetFreeKey;

  @override
  ConsumerState<ChatHistoryDrawer> createState() => _ChatHistoryDrawerState();
}

class _ChatHistoryDrawerState extends ConsumerState<ChatHistoryDrawer> {
  static const Duration _searchDebounceDuration = Duration(milliseconds: 200);

  late final TextEditingController _searchController;
  Timer? _searchDebounce;
  bool _hasSearchText = false;

  @override
  void initState() {
    super.initState();
    final String initialQuery =
        ref.read(historyControllerProvider.notifier).searchQuery;
    _searchController = TextEditingController(text: initialQuery);
    _hasSearchText = initialQuery.isNotEmpty;
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    final bool hasText = value.isNotEmpty;
    if (hasText != _hasSearchText) {
      setState(() {
        _hasSearchText = hasText;
      });
    }

    _searchDebounce?.cancel();
    _searchDebounce = Timer(_searchDebounceDuration, () {
      if (!mounted) {
        return;
      }
      unawaited(
        ref.read(historyControllerProvider.notifier).setSearchQuery(value),
      );
    });
  }

  void _clearSearch() {
    _searchDebounce?.cancel();
    _searchController.clear();
    if (_hasSearchText) {
      setState(() {
        _hasSearchText = false;
      });
    }
    unawaited(
      ref.read(historyControllerProvider.notifier).setSearchQuery(''),
    );
  }

  void _showSnackBar(String message) {
    if (!mounted) {
      return;
    }
    final ScaffoldMessengerState? messenger =
        ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _safeErrorMessage(Object error, String fallback) {
    if (error is AppDatabaseException) {
      return error.message;
    }
    return fallback;
  }

  Future<void> _handleTogglePin(ChatSession chat) async {
    try {
      final ChatSession updated = await ref
          .read(historyControllerProvider.notifier)
          .togglePinChat(chat.id);
      if (!mounted) {
        return;
      }
      _showSnackBar(
        updated.isPinned
            ? 'Pinned "${updated.title}".'
            : 'Unpinned "${updated.title}".',
      );
    } catch (error) {
      _showSnackBar(
        _safeErrorMessage(error, 'Unable to update pin status.'),
      );
    }
  }

  Future<void> _handleRename(ChatSession chat) async {
    final String? newTitle = await showDialog<String>(
      context: context,
      builder: (BuildContext dialogContext) => _RenameChatDialog(
        initialTitle: chat.title,
      ),
    );
    if (newTitle == null || !mounted) {
      return;
    }

    final String trimmed = newTitle.trim();
    if (trimmed.isEmpty || trimmed == chat.title) {
      return;
    }

    try {
      await ref.read(historyControllerProvider.notifier).renameChat(
            chatId: chat.id,
            title: trimmed,
          );
      if (!mounted) {
        return;
      }
      _showSnackBar('Renamed conversation to "$trimmed".');
    } catch (error) {
      _showSnackBar(
        _safeErrorMessage(error, 'Unable to rename conversation.'),
      );
    }
  }

  Future<void> _handleDelete(ChatSession chat) async {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('Delete conversation?'),
          content: Text(
            'Delete "${chat.title}" and all of its local messages and '
            'attached images? This action cannot be undone.',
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
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) {
      return;
    }

    try {
      await ref.read(historyControllerProvider.notifier).deleteChat(chat.id);
      if (!mounted) {
        return;
      }
      widget.onChatDeleted(chat.id);
      _showSnackBar('Deleted "${chat.title}".');
    } catch (error) {
      _showSnackBar(
        _safeErrorMessage(error, 'Unable to delete conversation.'),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final TextTheme textTheme = theme.textTheme;
    final AsyncValue<List<ChatSession>> historyAsync =
        ref.watch(historyControllerProvider);
    final int? providerCount =
        ref.watch(providersControllerProvider).valueOrNull?.length;
    final bool isSearching = _hasSearchText ||
        ref.read(historyControllerProvider.notifier).searchQuery.isNotEmpty;

    return Drawer(
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          Icons.auto_awesome_outlined,
                          size: 20,
                          color: colorScheme.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'BYOK AI Chat',
                          style: textTheme.titleLarge,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: widget.onNewChat,
                    icon: const Icon(Icons.add),
                    label: const Text('New Chat'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _searchController,
                    onChanged: _onSearchChanged,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: 'Search conversations...',
                      isDense: true,
                      prefixIcon: const Icon(Icons.search, size: 20),
                      suffixIcon: _hasSearchText
                          ? IconButton(
                              onPressed: _clearSearch,
                              tooltip: 'Clear search',
                              icon: const Icon(Icons.close, size: 18),
                            )
                          : null,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: historyAsync.when(
                loading: () => const Center(
                  child: CircularProgressIndicator(),
                ),
                error: (Object error, StackTrace stackTrace) =>
                    _DrawerErrorState(
                  message: _safeErrorMessage(
                    error,
                    'Unable to load chat history.',
                  ),
                  onRetry: () async {
                    await ref
                        .read(historyControllerProvider.notifier)
                        .refresh();
                  },
                ),
                data: (List<ChatSession> chats) {
                  if (chats.isEmpty) {
                    return _DrawerEmptyState(
                      isSearching: isSearching,
                      onClearSearch: _clearSearch,
                    );
                  }
                  return _buildChatList(context, chats);
                },
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (widget.onOpenGetFreeKey != null)
                    ListTile(
                      leading: const Icon(Icons.vpn_key_outlined),
                      title: const Text('Get a free API key'),
                      onTap: widget.onOpenGetFreeKey,
                    ),
                  ListTile(
                    leading: const Icon(Icons.hub_outlined),
                    title: const Text('Manage AI Providers'),
                    trailing: providerCount == null
                        ? null
                        : _CountBadge(count: providerCount),
                    onTap: widget.onOpenProviders,
                  ),
                  if (widget.onOpenProxy != null)
                    ListTile(
                      leading: Icon(
                        Icons.router_outlined,
                        color: widget.isProxyRunning
                            ? colorScheme.primary
                            : null,
                      ),
                      title: const Text('Local AI Proxy'),
                      trailing: widget.isProxyRunning
                          ? Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: colorScheme.primaryContainer,
                                borderRadius: BorderRadius.circular(
                                  AppTheme.radiusSmall,
                                ),
                              ),
                              child: Text(
                                'ON',
                                style: textTheme.labelSmall?.copyWith(
                                  color: colorScheme.onPrimaryContainer,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            )
                          : null,
                      onTap: widget.onOpenProxy,
                    ),
                  ListTile(
                    leading: const Icon(Icons.settings_outlined),
                    title: const Text('Settings'),
                    onTap: widget.onOpenSettings,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChatList(BuildContext context, List<ChatSession> chats) {
    final List<ChatSession> pinnedChats =
        chats.where((ChatSession chat) => chat.isPinned).toList(growable: false);
    final List<ChatSession> regularChats = chats
        .where((ChatSession chat) => !chat.isPinned)
        .toList(growable: false);
    final bool showSectionHeaders = pinnedChats.isNotEmpty;

    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      children: <Widget>[
        if (showSectionHeaders)
          const _DrawerSectionHeader(
            label: 'Pinned',
            icon: Icons.push_pin_outlined,
          ),
        for (final ChatSession chat in pinnedChats)
          _ChatHistoryTile(
            chat: chat,
            isActive: chat.id == widget.activeChatId,
            onTap: () => widget.onSelectChat(chat.id),
            onAction: (_ChatMenuAction action) => _handleMenuAction(
              chat,
              action,
            ),
          ),
        if (showSectionHeaders && regularChats.isNotEmpty)
          const _DrawerSectionHeader(label: 'Recent'),
        for (final ChatSession chat in regularChats)
          _ChatHistoryTile(
            chat: chat,
            isActive: chat.id == widget.activeChatId,
            onTap: () => widget.onSelectChat(chat.id),
            onAction: (_ChatMenuAction action) => _handleMenuAction(
              chat,
              action,
            ),
          ),
      ],
    );
  }

  void _handleMenuAction(ChatSession chat, _ChatMenuAction action) {
    switch (action) {
      case _ChatMenuAction.togglePin:
        unawaited(_handleTogglePin(chat));
      case _ChatMenuAction.rename:
        unawaited(_handleRename(chat));
      case _ChatMenuAction.delete:
        unawaited(_handleDelete(chat));
    }
  }
}

class _DrawerSectionHeader extends StatelessWidget {
  const _DrawerSectionHeader({
    required this.label,
    this.icon,
  });

  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Row(
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(
              icon,
              size: 14,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
          ],
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _ChatHistoryTile extends StatelessWidget {
  const _ChatHistoryTile({
    required this.chat,
    required this.isActive,
    required this.onTap,
    required this.onAction,
  });

  final ChatSession chat;
  final bool isActive;
  final VoidCallback onTap;
  final ValueChanged<_ChatMenuAction> onAction;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final TextTheme textTheme = theme.textTheme;

    final String messageLabel = chat.messageCount == 1
        ? '1 message'
        : '${chat.messageCount} messages';
    final String timestampLabel = _formatRelativeTimestamp(chat.updatedAt);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: isActive
            ? colorScheme.primaryContainer.withAlpha(180)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        child: ListTile(
          selected: isActive,
          selectedTileColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
          ),
          contentPadding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
          onTap: onTap,
          title: Row(
            children: <Widget>[
              if (chat.isPinned) ...<Widget>[
                Icon(
                  Icons.push_pin,
                  size: 14,
                  color: isActive
                      ? colorScheme.onPrimaryContainer
                      : colorScheme.primary,
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  chat.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
                    color: isActive
                        ? colorScheme.onPrimaryContainer
                        : colorScheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
          subtitle: Text(
            '$messageLabel · $timestampLabel',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodySmall?.copyWith(
              color: isActive
                  ? colorScheme.onPrimaryContainer.withAlpha(200)
                  : colorScheme.onSurfaceVariant,
            ),
          ),
          trailing: PopupMenuButton<_ChatMenuAction>(
            tooltip: 'Conversation options',
            icon: Icon(
              Icons.more_vert,
              size: 18,
              color: isActive
                  ? colorScheme.onPrimaryContainer
                  : colorScheme.onSurfaceVariant,
            ),
            onSelected: onAction,
            itemBuilder: (BuildContext menuContext) =>
                <PopupMenuEntry<_ChatMenuAction>>[
              PopupMenuItem<_ChatMenuAction>(
                value: _ChatMenuAction.togglePin,
                child: Row(
                  children: <Widget>[
                    Icon(
                      chat.isPinned
                          ? Icons.push_pin_outlined
                          : Icons.push_pin,
                      size: 18,
                    ),
                    const SizedBox(width: 12),
                    Text(chat.isPinned ? 'Unpin' : 'Pin'),
                  ],
                ),
              ),
              const PopupMenuItem<_ChatMenuAction>(
                value: _ChatMenuAction.rename,
                child: Row(
                  children: <Widget>[
                    Icon(Icons.edit_outlined, size: 18),
                    SizedBox(width: 12),
                    Text('Rename'),
                  ],
                ),
              ),
              PopupMenuItem<_ChatMenuAction>(
                value: _ChatMenuAction.delete,
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.delete_outline,
                      size: 18,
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
            ],
          ),
        ),
      ),
    );
  }

  String _formatRelativeTimestamp(DateTime timestamp) {
    final DateTime now = DateTime.now();
    final Duration difference = now.difference(timestamp);

    if (difference.inSeconds < 60 && !difference.isNegative) {
      return 'Just now';
    }
    if (difference.inMinutes < 60 && !difference.isNegative) {
      return '${difference.inMinutes}m ago';
    }

    final DateTime todayStart = DateTime(now.year, now.month, now.day);
    final DateTime yesterdayStart =
        todayStart.subtract(const Duration(days: 1));

    if (!timestamp.isBefore(todayStart)) {
      return DateFormat.jm().format(timestamp);
    }
    if (!timestamp.isBefore(yesterdayStart)) {
      return 'Yesterday';
    }
    if (timestamp.year == now.year) {
      return DateFormat.MMMd().format(timestamp);
    }
    return DateFormat.yMMMd().format(timestamp);
  }
}

class _DrawerEmptyState extends StatelessWidget {
  const _DrawerEmptyState({
    required this.isSearching,
    required this.onClearSearch,
  });

  final bool isSearching;
  final VoidCallback onClearSearch;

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
              isSearching
                  ? Icons.search_off_outlined
                  : Icons.chat_bubble_outline,
              size: 40,
              color: colorScheme.onSurfaceVariant.withAlpha(160),
            ),
            const SizedBox(height: 12),
            Text(
              isSearching ? 'No matching chats' : 'No conversations yet',
              style: theme.textTheme.titleSmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              isSearching
                  ? 'Try a different keyword or clear the search filter.'
                  : 'Start a new chat to begin a local conversation.',
              style: theme.textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
            if (isSearching) ...<Widget>[
              const SizedBox(height: 12),
              TextButton(
                onPressed: onClearSearch,
                child: const Text('Clear search'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DrawerErrorState extends StatelessWidget {
  const _DrawerErrorState({
    required this.message,
    required this.onRetry,
  });

  final String message;
  final Future<void> Function() onRetry;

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
              size: 36,
              color: colorScheme.error,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () {
                unawaited(onRetry());
              },
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        '$count',
        style: theme.textTheme.labelMedium?.copyWith(
          color: colorScheme.onSecondaryContainer,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _RenameChatDialog extends StatefulWidget {
  const _RenameChatDialog({required this.initialTitle});

  final String initialTitle;

  @override
  State<_RenameChatDialog> createState() => _RenameChatDialogState();
}

class _RenameChatDialogState extends State<_RenameChatDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialTitle);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final FormState? form = _formKey.currentState;
    if (form == null || !form.validate()) {
      return;
    }
    Navigator.of(context).pop(_controller.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Rename conversation'),
      content: Form(
        key: _formKey,
        child: TextFormField(
          controller: _controller,
          autofocus: true,
          maxLength: 120,
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => _submit(),
          decoration: const InputDecoration(
            labelText: 'Title',
            hintText: 'Enter conversation title',
          ),
          validator: (String? value) {
            if (value == null || value.trim().isEmpty) {
              return 'Please enter a conversation title.';
            }
            return null;
          },
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
