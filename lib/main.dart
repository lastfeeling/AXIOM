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
      theme: MifanTheme.light(liquidGlass: settings.liquidGlassEnabled),
      darkTheme: MifanTheme.dark(liquidGlass: settings.liquidGlassEnabled),
      themeMode: settings.themePreference.themeMode,
      home: const AdaptiveShell(),
    );
  }
}
