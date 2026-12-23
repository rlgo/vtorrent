import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/legacy.dart' as wm;

import 'app.dart';
import 'data/local_store.dart';
import 'models/profile.dart';
import 'state/app_providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final support = await getApplicationSupportDirectory();
  final store = LocalStore(Directory('${support.path}/vtorrent3'));
  var profiles = await store.loadProfiles();
  var settings = await store.loadSettings();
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
  await wm.windowManager.waitUntilReadyToShow(
    const wm.WindowOptions(
      size: Size(1440, 900),
      minimumSize: Size(1120, 700),
      center: true,
      title: 'vTorrent',
      backgroundColor: Colors.transparent,
    ),
    () async {
      await wm.windowManager.show();
      await wm.windowManager.focus();
    },
  );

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
