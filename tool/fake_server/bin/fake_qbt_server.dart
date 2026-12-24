// Standalone entry point for running the fake qBittorrent server with a
// Dart-only environment (no Flutter SDK required).
import '../../fake_qbt_server.dart' as server;

Future<void> main(List<String> args) => server.main(args);
