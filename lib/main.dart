import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'app/adaptive_shell.dart';
import 'app/providers.dart';
import 'app/theme.dart';
import 'core/l10n/app_i18n.dart';
import 'core/storage/app_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppI18n.ensureLoaded();
  PreloadedAppBootstrap? preloaded;
  try {
    final supportDir = await getApplicationSupportDirectory();
    final repository = AppRepository(storageDir: supportDir);
    final snapshot = await repository.load();
    AppI18n.setLanguage(snapshot.settings.language);
    preloaded = PreloadedAppBootstrap(
      repository: repository,
      snapshot: snapshot,
    );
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
    AppI18n.setLanguage(settings.language);
    return MaterialApp(
      title: 'AXIOM',
      debugShowCheckedModeBanner: false,
      locale: settings.language.locale,
      supportedLocales: const [
        Locale('en', 'US'),
        Locale('zh', 'CN'),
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
