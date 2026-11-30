import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/adaptive_shell.dart';
import 'app/providers.dart';
import 'app/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: AxiomApp()));
}

typedef MifanApp = AxiomApp;

class AxiomApp extends ConsumerWidget {
  const AxiomApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(
      appStateProvider.select((s) => s.data.settings),
    );
    return MaterialApp(
      title: 'AXIOM',
      debugShowCheckedModeBanner: false,
      theme: MifanTheme.light(settings: settings),
      darkTheme: MifanTheme.dark(settings: settings),
      themeMode: settings.themePreference.themeMode,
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
