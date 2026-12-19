import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/models.dart';
import '../data/chat_history_repository.dart';

/// Manages the persisted chat history list, live search filtering, and
/// chat-level CRUD actions for the history drawer.
class HistoryController extends AsyncNotifier<List<ChatSession>> {
  String _searchQuery = '';
  int _loadGeneration = 0;
  bool _isDisposed = false;

  /// Current normalized search query applied to the chat history list.
  String get searchQuery => _searchQuery;

  ChatHistoryRepository get _repository =>
      ref.read(chatHistoryRepositoryProvider);

  @override
  Future<List<ChatSession>> build() {
    _isDisposed = false;
    _loadGeneration++;
    ref.onDispose(() {
      _isDisposed = true;
    });

    final ChatHistoryRepository repository =
        ref.watch(chatHistoryRepositoryProvider);
    return _loadChats(repository, searchQuery: _searchQuery);
  }

  /// Reloads the chat list using the active [searchQuery].
  Future<void> refresh() async {
    final int generation = ++_loadGeneration;
    state = const AsyncValue<List<ChatSession>>.loading();
    final AsyncValue<List<ChatSession>> next =
        await AsyncValue.guard<List<ChatSession>>(
      () => _loadChats(_repository, searchQuery: _searchQuery),
    );
    if (_isDisposed || generation != _loadGeneration) {
      return;
    }
    state = next;
  }

  /// Updates [searchQuery] and refreshes results without flashing a full-screen
  /// loading state when data is already present.
  Future<void> setSearchQuery(String query) async {
    final String normalizedQuery = query.trim();
    if (_searchQuery == normalizedQuery && state.hasValue) {
      return;
    }

    _searchQuery = normalizedQuery;
    final int generation = ++_loadGeneration;
    if (!state.hasValue) {
      state = const AsyncValue<List<ChatSession>>.loading();
    }

    final AsyncValue<List<ChatSession>> next =
        await AsyncValue.guard<List<ChatSession>>(
      () => _loadChats(_repository, searchQuery: _searchQuery),
    );
    if (_isDisposed || generation != _loadGeneration) {
      return;
    }
    state = next;
  }

  /// Creates a new chat session and refreshes history state.
  Future<ChatSession> createChat({
    String title = 'New Chat',
    String? systemPrompt,
    double temperature = 0.7,
    String? providerId,
    String? modelId,
  }) async {
    final ChatSession created = await _repository.createChat(
      title: title,
      systemPrompt: systemPrompt,
      temperature: temperature,
      providerId: providerId,
      modelId: modelId,
    );
    await _reloadSilently();
    return created;
  }

  /// Renames [chatId] to [title] and refreshes history state.
  Future<ChatSession> renameChat({
    required String chatId,
    required String title,
  }) async {
    final ChatSession updated = await _repository.renameChat(
      chatId: chatId,
      title: title,
    );
    await _reloadSilently();
    return updated;
  }

  /// Toggles the pinned status of [chatId] and refreshes history state.
  Future<ChatSession> togglePinChat(String chatId) async {
    final ChatSession updated = await _repository.togglePinChat(chatId);
    await _reloadSilently();
    return updated;
  }

  /// Deletes [chatId] and its local image attachments, then refreshes state.
  Future<void> deleteChat(String chatId) async {
    await _repository.deleteChat(chatId);
    await _reloadSilently();
  }

  /// Deletes all chats and their local image attachments, then refreshes state.
  Future<void> deleteAllChats() async {
    await _repository.deleteAllChats();
    await _reloadSilently();
  }

  /// Quietly re-fetches the chat list without showing a loading spinner or
  /// throwing on transient background sync errors.
  Future<void> syncQuietly() async {
    final int generation = ++_loadGeneration;
    final AsyncValue<List<ChatSession>> next =
        await AsyncValue.guard<List<ChatSession>>(
      () => _loadChats(_repository, searchQuery: _searchQuery),
    );
    if (_isDisposed || generation != _loadGeneration) {
      return;
    }
    if (next.hasValue || !state.hasValue) {
      state = next;
    }
  }

  Future<void> _reloadSilently() async {
    final int generation = ++_loadGeneration;
    final List<ChatSession> updated = await _loadChats(
      _repository,
      searchQuery: _searchQuery,
    );
    if (_isDisposed || generation != _loadGeneration) {
      return;
    }
    state = AsyncValue<List<ChatSession>>.data(updated);
  }

  Future<List<ChatSession>> _loadChats(
    ChatHistoryRepository repository, {
    required String searchQuery,
  }) {
    return repository.getChats(
      searchQuery: searchQuery.isEmpty ? null : searchQuery,
    );
  }
}

/// Primary Riverpod provider for chat history state and mutations.
final AsyncNotifierProvider<HistoryController, List<ChatSession>>
    historyControllerProvider =
    AsyncNotifierProvider<HistoryController, List<ChatSession>>(
  HistoryController.new,
);
