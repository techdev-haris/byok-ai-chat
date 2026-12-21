import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'core/ads/ads.dart';
import 'core/database/app_database.dart';
import 'core/router/app_router.dart';
import 'core/theme/theme.dart';
import 'features/proxy/proxy.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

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
class ByokAiChatApp extends ConsumerStatefulWidget {
  const ByokAiChatApp({super.key});

  @override
  ConsumerState<ByokAiChatApp> createState() => _ByokAiChatAppState();
}

class _ByokAiChatAppState extends ConsumerState<ByokAiChatApp> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      unawaited(
        ref.read(appOpenAdManagerProvider).initializeAndShowOnceOnAppOpen(),
      );
      if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        ref.read(localProxyControllerProvider);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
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
