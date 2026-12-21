import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/chat/chat.dart';
import '../../features/providers/providers.dart';
import '../../features/proxy/proxy.dart';
import '../../features/settings/settings.dart';

/// Named route paths used across the application's [GoRouter] configuration.
abstract final class AppRoutes {
  static const String home = '/';
  static const String providers = '/providers';
  static const String providerModels = '/providers/:providerId/models';
  static const String settings = '/settings';
  static const String getFreeApiKey = '/get-free-api-key';
  static const String localProxy = '/local-proxy';

  /// Builds the concrete path for a provider's model catalog screen.
  static String providerModelsPath(String providerId) {
    return '/providers/${Uri.encodeComponent(providerId)}/models';
  }
}

/// Application-wide [GoRouter] provider connecting the multimodal chat
/// workspace, provider & model management screens, and settings.
final Provider<GoRouter> appRouterProvider = Provider<GoRouter>(
  (Ref ref) {
    final GoRouter router = GoRouter(
      initialLocation: AppRoutes.home,
      routes: <RouteBase>[
        GoRoute(
          path: AppRoutes.home,
          name: 'chat',
          builder: (BuildContext context, GoRouterState state) {
            return const ChatScreen();
          },
        ),
        GoRoute(
          path: AppRoutes.providers,
          name: 'providers',
          builder: (BuildContext context, GoRouterState state) {
            return ProviderListScreen(
              onOpenGetFreeKey: () {
                unawaited(context.push(AppRoutes.getFreeApiKey));
              },
            );
          },
        ),
        GoRoute(
          path: AppRoutes.providerModels,
          name: 'providerModels',
          builder: (BuildContext context, GoRouterState state) {
            final String providerId = state.pathParameters['providerId'] ?? '';
            return ModelFetcherScreen(providerId: providerId);
          },
        ),
        GoRoute(
          path: AppRoutes.settings,
          name: 'settings',
          builder: (BuildContext context, GoRouterState state) {
            return SettingsScreen(
              onOpenProviders: () {
                unawaited(context.push(AppRoutes.providers));
              },
              onOpenProxy: () {
                unawaited(context.push(AppRoutes.localProxy));
              },
              onOpenGetFreeKey: () {
                unawaited(context.push(AppRoutes.getFreeApiKey));
              },
              onAllChatsCleared: () {
                ref.read(chatControllerProvider.notifier).startNewChat();
              },
            );
          },
        ),
        GoRoute(
          path: AppRoutes.getFreeApiKey,
          name: 'getFreeApiKey',
          builder: (BuildContext context, GoRouterState state) {
            return GetFreeApiKeyScreen(
              onOpenProviders: () {
                unawaited(context.push(AppRoutes.providers));
              },
            );
          },
        ),
        GoRoute(
          path: AppRoutes.localProxy,
          name: 'localProxy',
          builder: (BuildContext context, GoRouterState state) {
            return const LocalProxyScreen();
          },
        ),
      ],
      errorBuilder: (BuildContext context, GoRouterState state) {
        return _RouterErrorScreen(location: state.uri.toString());
      },
    );

    ref.onDispose(router.dispose);
    return router;
  },
);

class _RouterErrorScreen extends StatelessWidget {
  const _RouterErrorScreen({required this.location});

  final String location;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Page Not Found'),
      ),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Container(
                    width: 60,
                    height: 60,
                    decoration: BoxDecoration(
                      color: colorScheme.errorContainer,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.explore_off_outlined,
                      size: 30,
                      color: colorScheme.onErrorContainer,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Unable to open this screen',
                    style: theme.textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'The requested route ($location) is unavailable.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: () => context.go(AppRoutes.home),
                    icon: const Icon(Icons.home_outlined),
                    label: const Text('Back to Home'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
