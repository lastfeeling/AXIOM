import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'app/adaptive_shell.dart';
import 'app/providers.dart';
import 'app/theme.dart';
import 'core/adapter/windows_desktop_bridge.dart';
import 'core/storage/app_repository.dart';
import 'models/app_settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  PreloadedAppBootstrap? preloaded;
  try {
    final supportDir = await getApplicationSupportDirectory();
    final repository = AppRepository(storageDir: supportDir);
    final snapshot = await repository.load();
    preloaded = PreloadedAppBootstrap(
      repository: repository,
      snapshot: snapshot,
    );
    if (Platform.isWindows) {
      final settings = snapshot.settings;
      final darkMode = switch (settings.themePreference) {
        ThemePreference.system => -1,
        ThemePreference.light => 0,
        ThemePreference.dark => 1,
      };
      await WindowsDesktopBridge.setWindowAcrylic(
        enabled: settings.liquidGlassEnabled,
        darkMode: darkMode,
      );
    }
  } catch (_) {
    // Graceful fallback: AppStateNotifier.initialize() handles loading normally.
  }
  runApp(
    ProviderScope(
      overrides: [
        if (preloaded != null)
          preloadedBootstrapProvider.overrideWithValue(preloaded),
      ],
      child: const AxiomApp(),
    ),
  );
}

typedef MifanApp = AxiomApp;

class AxiomApp extends ConsumerWidget {
  const AxiomApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (settings, initialized) = ref.watch(
      appStateProvider.select((s) => (s.data.settings, s.initialized)),
    );
    return MaterialApp(
      title: 'AXIOM',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [
        Locale('zh', 'CN'),
        Locale('en', 'US'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: MifanTheme.light(settings: settings),
      darkTheme: MifanTheme.dark(settings: settings),
      themeMode: settings.themePreference.themeMode,
      themeAnimationDuration:
          initialized ? kThemeAnimationDuration : Duration.zero,
      builder: (context, child) {
        if (!settings.customTextScaleEnabled || child == null) {
          return child ?? const SizedBox.shrink();
        }
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(
            textScaler: TextScaler.linear(settings.textScaleFactor),
          ),
          child: child,
        );
      },
      home: const AdaptiveShell(),
    );
  }
}
