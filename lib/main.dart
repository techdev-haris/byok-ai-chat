import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/database/app_database.dart';
import 'core/router/app_router.dart';
import 'core/theme/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    await AppDatabase.instance.database;
  } catch (_) {
    // Allow the app shell to boot so Riverpod providers surface any database
    // initialization failure cleanly inside the UI instead of white-screening.
  }

  runApp(
    const ProviderScope(
      child: ByokAiChatApp(),
    ),
  );
}

/// Root Material 3 application widget for BYOK Multimodal AI Chat.
class ByokAiChatApp extends ConsumerWidget {
  const ByokAiChatApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final GoRouter router = ref.watch(appRouterProvider);
    final ThemeMode themeMode = ref.watch(themeModeProvider);

    return MaterialApp.router(
      title: 'BYOK AI Chat',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const <Locale>[
        Locale('en'),
      ],
      routerConfig: router,
    );
  }
}
