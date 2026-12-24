import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vtorrent3/data/local_store.dart';

void main() {
  test('LocalStore persists window size, position and maximized state', () async {
    final dir = Directory.systemTemp.createTempSync('vtorrent3_window_test_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = LocalStore(dir);

    expect(await store.loadWindowState(), isNull);

    const saved = WindowState(x: 120, y: 80, width: 1312, height: 840, maximized: false);
    await store.saveWindowState(saved);
    final loaded = await store.loadWindowState();
    expect(loaded, isNotNull);
    expect(loaded!.x, 120);
    expect(loaded.y, 80);
    expect(loaded.width, 1312);
    expect(loaded.height, 840);
    expect(loaded.maximized, isFalse);

    await store.saveWindowState(saved.copyWith(maximized: true));
    expect((await store.loadWindowState())!.maximized, isTrue);
  });

  test('LocalStore falls back to null for missing or corrupt window state', () async {
    final dir = Directory.systemTemp.createTempSync('vtorrent3_window_corrupt_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = LocalStore(dir);
    await dir.create(recursive: true);
    File('${dir.path}/window_state.json').writeAsStringSync('{not json');
    expect(await store.loadWindowState(), isNull);

    File('${dir.path}/window_state.json').writeAsStringSync('{"x":0,"y":0,"width":-10,"height":700}');
    expect(await store.loadWindowState(), isNull);

    File('${dir.path}/window_state.json').writeAsStringSync('{"x":0,"y":0,"width":1200,"height":800,"maximized":true}');
    final loaded = await store.loadWindowState();
    expect(loaded, isNotNull);
    expect(loaded!.maximized, isTrue);
  });
}
