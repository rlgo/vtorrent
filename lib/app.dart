import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme.dart';
import 'features/connections/connect_screen.dart';
import 'features/shell/app_shell.dart';
import 'state/app_providers.dart';

class VTorrentApp extends ConsumerStatefulWidget {
  const VTorrentApp({super.key});

  @override
  ConsumerState<VTorrentApp> createState() => _VTorrentAppState();
}

class _VTorrentAppState extends ConsumerState<VTorrentApp> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(sessionProvider.notifier).autoConnect();
    });
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = switch (ref.watch(settingsProvider.select((s) => s.themeMode))) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    return MaterialApp(
      title: 'vTorrent',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      home: const _RootGate(),
    );
  }
}

class _RootGate extends ConsumerWidget {
  const _RootGate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    if (session.hasData) {
      return const AppShell();
    }
    return const ConnectScreen();
  }
}
