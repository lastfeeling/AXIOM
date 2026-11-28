import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/adaptive_shell.dart';
import 'app/providers.dart';
import 'app/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: MifanApp()));
}

class MifanApp extends ConsumerWidget {
  const MifanApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(
      appStateProvider.select((s) => s.data.settings),
    );
    return MaterialApp(
      title: 'Mifan',
      debugShowCheckedModeBanner: false,
      theme: MifanTheme.light(liquidGlass: settings.liquidGlassEnabled),
      darkTheme: MifanTheme.dark(liquidGlass: settings.liquidGlassEnabled),
      themeMode: settings.themePreference.themeMode,
      home: const AdaptiveShell(),
    );
  }
}
