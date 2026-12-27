import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/legacy.dart' as wm;

import 'app.dart';
import 'data/local_store.dart';
import 'models/profile.dart';
import 'state/app_providers.dart';

Future<void> main() async {
  LucideIcons.forceCompileTimeTreeShaking();
  WidgetsFlutterBinding.ensureInitialized();

  final support = await getApplicationSupportDirectory();
  final store = LocalStore(Directory('${support.path}/vtorrent'));
  var profiles = await store.loadProfiles();
  var settings = await store.loadSettings();
  final windowState = _sanitizeWindowState(await store.loadWindowState());
  SecretStore secrets = KeychainSecretStore();

  // Opt-in developer/demo mode. Only compiled in when explicitly requested:
  //   flutter run -d macos --dart-define=VTORRENT_DEV_URL=http://127.0.0.1:8088
  // It uses in-memory credentials so it can connect to tool/fake_qbt_server.dart
  // without writing anything to the real Keychain or profile store.
  const devUrl = String.fromEnvironment('VTORRENT_DEV_URL');
  if (devUrl.isNotEmpty) {
    const devPassword = String.fromEnvironment('VTORRENT_DEV_PASSWORD', defaultValue: 'adminadmin');
    const devUser = String.fromEnvironment('VTORRENT_DEV_USER', defaultValue: 'admin');
    final memorySecrets = MemorySecretStore();
    final devProfile = Profile(
      id: 'dev-demo',
      name: const String.fromEnvironment('VTORRENT_DEV_NAME', defaultValue: 'Demo server'),
      baseUrl: Profile.normalizeBaseUrl(devUrl),
      username: devUser,
    );
    await memorySecrets.write(devProfile.id, const SecretBundle(password: devPassword));
    secrets = memorySecrets;
    profiles = [devProfile];
    settings = settings.copyWith(lastProfileId: devProfile.id);
  }

  await wm.windowManager.ensureInitialized();
  final initialSize = windowState == null
      ? const Size(1440, 900)
      : Size(windowState.width, windowState.height);
  await wm.windowManager.waitUntilReadyToShow(
    wm.WindowOptions(
      size: initialSize,
      minimumSize: const Size(1120, 700),
      center: windowState == null,
      title: 'vTorrent',
      backgroundColor: Colors.transparent,
    ),
  );
  await wm.windowManager.show();
  if (windowState != null) {
    await wm.windowManager.setBounds(
      Rect.fromLTWH(windowState.x, windowState.y, windowState.width, windowState.height),
    );
  }
  await wm.windowManager.focus();
  final normalBounds = windowState != null
      ? Rect.fromLTWH(windowState.x, windowState.y, windowState.width, windowState.height)
      : await wm.windowManager.getBounds();
  final maximized = windowState == null || windowState.maximized;
  if (maximized) await wm.windowManager.maximize();
  _WindowStateKeeper(store, normalBounds: normalBounds, maximized: maximized).attach();

  runApp(
    ProviderScope(
      overrides: [
        bootstrapProvider.overrideWithValue(
          AppBootstrap(store: store, secrets: secrets, profiles: profiles, settings: settings),
        ),
      ],
      child: const VTorrentApp(),
    ),
  );
}


WindowState? _sanitizeWindowState(WindowState? state) {
  if (state == null) return null;
  final width = state.width < 1120 ? 1120.0 : state.width;
  final height = state.height < 700 ? 700.0 : state.height;
  if (width == state.width && height == state.height) return state;
  return state.copyWith(width: width, height: height);
}

/// Persists normal window bounds and the maximized flag as the user resizes,
/// moves, maximizes or restores the window.
class _WindowStateKeeper with wm.WindowListener {
  _WindowStateKeeper(
    this._store, {
    required Rect normalBounds,
    required bool maximized,
  }) : _normalBounds = normalBounds,
       _maximized = maximized;

  final LocalStore _store;
  Rect _normalBounds;
  bool _maximized;
  Timer? _debounce;
  Future<void> _saveChain = Future<void>.value();

  void attach() {
    wm.windowManager.addListener(this);
  }

  void _scheduleCapture() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => unawaited(_capture()));
  }

  Future<void> _capture() async {
    try {
      final maximized = await wm.windowManager.isMaximized();
      _maximized = maximized;
      if (!maximized) {
        final bounds = await wm.windowManager.getBounds();
        if (bounds.width > 0 && bounds.height > 0) _normalBounds = bounds;
      }
      _write();
    } catch (_) {}
  }

  void _write() {
    final state = WindowState(
      x: _normalBounds.left,
      y: _normalBounds.top,
      width: _normalBounds.width,
      height: _normalBounds.height,
      maximized: _maximized,
    );
    _saveChain = _saveChain.then((_) => _store.saveWindowState(state)).catchError((Object _) {});
  }

  @override
  void onWindowResize() => _scheduleCapture();

  @override
  void onWindowResized() => _scheduleCapture();

  @override
  void onWindowMove() => _scheduleCapture();

  @override
  void onWindowMoved() => _scheduleCapture();

  @override
  void onWindowMaximize() {
    _maximized = true;
    _write();
  }

  @override
  void onWindowUnmaximize() {
    _maximized = false;
    _scheduleCapture();
  }

  @override
  void onWindowClose() {
    _debounce?.cancel();
    unawaited(_capture());
  }
}
