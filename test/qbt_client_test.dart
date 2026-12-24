import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:vtorrent3/core/errors.dart';
import 'package:vtorrent3/data/qbt_client.dart';
import 'package:vtorrent3/data/sync_merger.dart';
import 'package:vtorrent3/features/preferences/preference_schema.dart';
import 'package:vtorrent3/models/profile.dart';

import '../tool/fake_qbt_server.dart';

Profile _profile(int port) => Profile(id: 'test', name: 'Fake', baseUrl: 'http://127.0.0.1:$port', username: 'admin');

void main() {
  group('QbtClient against the demo server', () {
    late FakeQbtServer server;
    late QbtClient client;

    setUp(() async {
      server = FakeQbtServer(port: 0);
      final port = await server.start();
      client = QbtClient(profile: _profile(port), secret: const SecretBundle(password: 'adminadmin'));
    });

    tearDown(() async {
      await server.close();
    });

    test('rejects wrong credentials with a structured auth error', () async {
      final bad = QbtClient(profile: _profile(server.boundPort), secret: const SecretBundle(password: 'nope'));
      await expectLater(
        bad.login(),
        throwsA(isA<QbtException>().having((e) => e.kind, 'kind', QbtErrorKind.auth)),
      );
    });

    test('logs in, reads capabilities and build info', () async {
      await client.login();
      final caps = await client.fetchCapabilities();
      expect(caps.appVersion, 'v5.3.1');
      expect(caps.webApiVersion, '2.16.2');
      expect(caps.qt, '6.10.1');
      expect(caps.libtorrent, '2.0.11');
      expect(caps.bitness, 64);
      expect(caps.useStartStop, isTrue);
      expect(caps.supportsCategoryLimits, isTrue);
      expect(await client.defaultSavePath(), '/downloads');
    });

    test('sync maindata full + incremental merging', () async {
      await client.login();
      await client.fetchCapabilities();
      final first = applySyncDelta(const SyncSnapshot(), await client.syncMainData(0));
      expect(first.rid, greaterThan(0));
      expect(first.torrents.length, 1000);
      expect(first.categories.keys, contains('Linux'));
      expect(first.tags, contains('iso'));
      expect(first.serverState.dlInfoSpeed, greaterThan(0));
      expect(first.serverState.freeSpaceOnDisk, greaterThan(0));

      final second = applySyncDelta(first, await client.syncMainData(first.rid));
      expect(second.rid, greaterThan(first.rid));
      expect(second.torrents.length, 1000);
      // The demo catalogue uses legal open-source / Creative Commons fixtures.
      final names = first.torrents.values.map((t) => t.name).toList();
      expect(names, contains('Big.Buck.Bunny.2008.2160p.60fps.Blender.Open.Movie'));
      expect(names.any((n) => n.toLowerCase().contains('dune')), isFalse);
      expect(names.any((n) => n.toLowerCase().contains('oppenheimer')), isFalse);
    });

    test('torrent actions update state, categories, tags and details', () async {
      await client.login();
      await client.fetchCapabilities();
      var snap = applySyncDelta(const SyncSnapshot(), await client.syncMainData(0));
      final target = snap.torrents.values.firstWhere((t) => t.isDownloading);
      final hash = target.hash;

      // Files, trackers and peers are available.
      final files = await client.torrentFiles(hash);
      expect(files, isNotEmpty);
      expect(files.first['name'], isNotEmpty);
      final trackers = await client.torrentTrackers(hash);
      expect(trackers.any((t) => (t['url'] as String).contains('** [DHT]')), isTrue);
      final normalTrackers = trackers.where((t) => !(t['url'] as String).startsWith('**')).toList();
      expect(normalTrackers.length, greaterThanOrEqualTo(5));
      expect(normalTrackers.map((t) => t['tier']).toSet().length, greaterThan(1));
      final peers = await client.torrentPeers(hash);
      final peerList = (peers['peers'] as Map).values.cast<Map>().toList();
      expect(peerList.length, 30);
      expect(peerList.map((p) => p['country']).toSet().length, greaterThan(1));
      expect(peerList.map((p) => p['client']).toSet().length, greaterThan(1));
      final states = await client.pieceStates(hash);
      final props = await client.torrentProperties(hash);
      final pieceCount = props['pieces_num'] as int;
      final pieceSize = props['pieces_size'] as int;
      expect(states.length, pieceCount);
      expect(pieceCount, greaterThan(100));
      const allowedPieceSizes = [16 * 1024, 32 * 1024, 64 * 1024, 128 * 1024, 256 * 1024, 512 * 1024, 1024 * 1024, 2 * 1024 * 1024, 4 * 1024 * 1024, 8 * 1024 * 1024, 16 * 1024 * 1024, 32 * 1024 * 1024];
      expect(allowedPieceSizes, contains(pieceSize));
      // Downloaded pieces are scattered and match pieces_have deterministically.
      final doneIndexes = [for (var i = 0; i < states.length; i++) if (states[i] == 2) i];
      expect(doneIndexes.length, props['pieces_have']);
      if (doneIndexes.isNotEmpty && doneIndexes.length < pieceCount) {
        expect(doneIndexes.any((i) => i >= doneIndexes.length), isTrue);
      }
      expect(states.any((state) => state == 1), isTrue);
      expect(await client.pieceStates(hash), states);
      // Different torrents have different realistic piece counts and sizes.
      final pieceSizes = <int>{};
      final pieceCounts = <int>{};
      for (final t in snap.torrents.values.take(12)) {
        final p = await client.torrentProperties(t.hash);
        pieceSizes.add(p['pieces_size'] as int);
        pieceCounts.add(p['pieces_num'] as int);
      }
      expect(pieceSizes.length, greaterThan(1));
      expect(pieceCounts.length, greaterThan(1));

      // Stop, then start (qBittorrent 5.x uses /stop and /start).
      await client.stopTorrents([hash]);
      await client.syncMainData(0); // advance simulation does not apply state; fetch fresh full snapshot below
      snap = applySyncDelta(const SyncSnapshot(), await client.syncMainData(0));
      expect(snap.torrents[hash]!.isStopped, isTrue);

      await client.startTorrents([hash]);
      snap = applySyncDelta(const SyncSnapshot(), await client.syncMainData(0));
      expect(snap.torrents[hash]!.isStopped, isFalse);

      // Rename, category, location, tags, comment.
      await client.renameTorrent(hash, 'Renamed by test');
      await client.setCategory([hash], 'Linux');
      await client.setLocation([hash], '/downloads/renamed');
      await client.addTags([hash], ['test-tag']);
      await client.removeTags([hash], ['iso']);
      await client.setComment([hash], 'QA comment');
      snap = applySyncDelta(const SyncSnapshot(), await client.syncMainData(0));
      final updated = snap.torrents[hash]!;
      expect(updated.name, 'Renamed by test');
      expect(updated.category, 'Linux');
      expect(updated.savePath, '/downloads/renamed');
      expect(updated.tags, contains('test-tag'));
      expect(updated.tags, isNot(contains('iso')));
      expect(updated.comment, 'QA comment');

      // File priority and trackers.
      await client.setFilePriority(hash, [0], 0);
      expect((await client.torrentFiles(hash)).first['priority'], 0);
      await client.addTrackers(hash, ['https://new.tracker.example/announce']);
      expect((await client.torrentTrackers(hash)).any((t) => t['url'] == 'https://new.tracker.example/announce'), isTrue);
      await client.editTracker(hash, 'https://new.tracker.example/announce', 'https://edited.tracker.example/announce', supportsTier: true, tier: 2);
      expect((await client.torrentTrackers(hash)).any((t) => t['url'] == 'https://edited.tracker.example/announce'), isTrue);
      await client.removeTrackers(hash, ['https://edited.tracker.example/announce']);
      expect((await client.torrentTrackers(hash)).any((t) => t['url'] == 'https://edited.tracker.example/announce'), isFalse);

      // Delete.
      await client.deleteTorrents([hash], deleteFiles: false);
      snap = applySyncDelta(const SyncSnapshot(), await client.syncMainData(0));
      expect(snap.torrents.containsKey(hash), isFalse);
    });

    test('global transfer controls and preferences round-trip', () async {
      await client.login();
      await client.fetchCapabilities();
      var snap = applySyncDelta(const SyncSnapshot(), await client.syncMainData(0));
      final altBefore = snap.serverState.useAltSpeedLimits;
      await client.toggleAltSpeedLimits();
      snap = applySyncDelta(const SyncSnapshot(), await client.syncMainData(0));
      expect(snap.serverState.useAltSpeedLimits, !altBefore);

      await client.setGlobalDownloadLimit(2 * 1024 * 1024);
      await client.setGlobalUploadLimit(512 * 1024);
      snap = applySyncDelta(const SyncSnapshot(), await client.syncMainData(0));
      expect(snap.serverState.dlRateLimit, 2 * 1024 * 1024);
      expect(snap.serverState.upRateLimit, 512 * 1024);
      final limits = await client.getSpeedLimits();
      expect(limits['dl_limit'], 2 * 1024 * 1024);
      await client.setSpeedLimits(
        dlLimit: 3 * 1024 * 1024,
        upLimit: 768 * 1024,
        altDlLimit: 512 * 1024,
        altUpLimit: 256 * 1024,
      );
      final combined = await client.getSpeedLimits();
      expect(combined['dl_limit'], 3 * 1024 * 1024);
      expect(combined['up_limit'], 768 * 1024);
      expect(combined['alt_dl_limit'], 512 * 1024);
      expect(combined['alt_up_limit'], 256 * 1024);

      final prefs = await client.appPreferences();
      for (final field in kPrefFields) {
        expect(prefs.containsKey(field.key) || field.isSecret, isTrue, reason: 'missing preference ${field.key}');
      }
      expect(prefs['save_path'], '/downloads');
      await client.setAppPreferences({'max_active_downloads': 7, 'save_path': '/downloads/new'});
      final updated = await client.appPreferences();
      expect(updated['max_active_downloads'], 7);
      expect(updated['save_path'], '/downloads/new');
      // Unrelated keys survive a partial update.
      expect(updated['listen_port'], 6881);
    });

    test('streams completed files to disk and cleans up partial files', () async {
      await client.login();
      await client.fetchCapabilities();
      final data = await client.syncMainData(0);
      final torrents = (data['torrents'] as Map).values.whereType<Map>().toList();
      final torrent = torrents.firstWhere((t) => (t['name'] as String).contains('ubuntu'));
      final hash = torrent['hash'] as String;
      final file = torrent['name'] as String;
      final dir = Directory.systemTemp.createTempSync('vtorrent_stream_');
      addTearDown(() => dir.deleteSync(recursive: true));

      final destination = '${dir.path}/download.iso';
      var received = 0;
      await client.downloadTorrentFileToFile(hash, file, destination, onProgress: (r, total) {
        received = r;
        expect(total, 256 * 1024);
      });
      final result = File(destination);
      expect(await result.exists(), isTrue);
      expect(await result.length(), 256 * 1024);
      final bytes = await result.readAsBytes();
      expect(bytes[0], 0);
      expect(bytes[255], 255);
      expect(bytes[256], 0);
      expect(received, 256 * 1024);
      expect(await File('$destination.part').exists(), isFalse);

      final missing = '${dir.path}/missing.iso';
      await expectLater(
        client.downloadTorrentFileToFile(hash, 'does-not-exist.iso', missing),
        throwsA(isA<QbtException>()),
      );
      expect(await File(missing).exists(), isFalse);
      expect(await File('$missing.part').exists(), isFalse);
    });

    test('adds torrents via magnet links and multipart files', () async {
      await client.login();
      await client.fetchCapabilities();
      final before = (await client.syncMainData(0))['torrents'] as Map;
      final result = await client.addTorrent(
        urls: ['magnet:?xt=urn:btih:1234567890123456789012345678901234567890&dn=Test%20Magnet'],
        category: 'Linux',
        tags: ['iso', 'test'],
        stopped: true,
      );
      expect(result.added, 1);
      final after = (await client.syncMainData(0))['torrents'] as Map;
      expect(after.length, before.length + 1);
      final added = after.values.whereType<Map>().firstWhere((t) => (t['name'] as String).contains('Test Magnet'));
      expect(added['category'], 'Linux');
      expect(added['tags'], contains('iso'));
      expect(added['state'], 'stoppedDL');

      final fileResult = await client.addTorrent(files: [(name: 'sample.torrent', bytes: Uint8List.fromList(utf8.encode('d4:infod4:name4:testee'))), (name: 'second.torrent', bytes: Uint8List.fromList(utf8.encode('d4:infod4:name4:testee')))]);
      expect(fileResult.added, greaterThanOrEqualTo(1));
    });

    test('search, RSS, logs, creator, cookies and directory browser', () async {
      await client.login();
      await client.fetchCapabilities();

      // Search
      final plugins = await client.searchPlugins();
      expect(plugins.length, 3);
      final jobId = await client.searchStart(pattern: 'ubuntu');
      var status = await client.searchStatus();
      expect(status.first['status'], 'Running');
      await client.searchStatus();
      await client.searchStatus();
      status = await client.searchStatus(id: jobId);
      expect(status.first['status'], 'Stopped');
      final results = await client.searchResults(jobId);
      expect((results['results'] as List).length, 16);
      await client.searchDownloadTorrent(pluginName: 'demo', torrentUrl: 'magnet:?xt=urn:btih:2222222222222222222222222222222222222222&dn=From%20Search');
      await client.searchStop(jobId);
      await client.searchDelete(jobId);
      expect(await client.searchStatus(), isEmpty);

      // RSS
      final items = await client.rssItems(withData: true);
      expect(items.keys, containsAll(['Tech', 'Media', 'qBittorrent Releases']));
      final rules = await client.rssRules();
      expect(rules.keys, containsAll(['Ubuntu ISOs', '4K Movies']));
      final matches = await client.rssMatchingArticles('Ubuntu ISOs');
      expect(matches['Tech\\Linux Releases'], isNotEmpty);
      await client.rssMarkAsRead('Tech\\Linux Releases', articleId: 'lin-1');
      await client.rssSetRule('New Rule', {'enabled': true, 'mustContain': 'test', 'affectedFeeds': ['https://releases.example.org/linux.rss']});
      expect((await client.rssRules()).containsKey('New Rule'), isTrue);
      await client.rssCloneRule('New Rule', 'Cloned Rule');
      expect((await client.rssRules()).containsKey('Cloned Rule'), isTrue);
      await client.rssRenameRule('Cloned Rule', 'Renamed Rule');
      expect((await client.rssRules()).containsKey('Renamed Rule'), isTrue);
      await client.rssRemoveRule('Renamed Rule');
      await client.rssAddFolder('Imports');
      await client.rssAddFeed('https://imports.example/feed.xml', 'Imports\\Example');
      expect((await client.rssItems(withData: true))['Imports'], isA<Map>());

      // Logs
      final mainLogs = await client.mainLog();
      expect(mainLogs.length, greaterThan(5));
      final afterFirst = await client.mainLog(lastKnownId: (mainLogs.last['id'] as num).toInt());
      expect(afterFirst, isEmpty);
      final peerLogs = await client.peerLog();
      expect(peerLogs.length, 4);

      // Creator
      final taskId = await client.creatorAddTask({'sourcePath': '/downloads/ubuntu.iso', 'format': 'hybrid', 'pieceSize': 0, 'private': false});
      expect(taskId, isNotEmpty);
      await client.creatorStatus();
      await client.creatorStatus();
      await client.creatorStatus();
      final tasks = await client.creatorStatus(taskId: taskId);
      expect(tasks.first['status'], 'Finished');
      expect(tasks.first['progress'], 100);
      final torrentBytes = await client.creatorTorrentFile(taskId);
      expect(utf8.decode(torrentBytes), contains('fake-torrent-$taskId'));
      await client.creatorDeleteTask(taskId);
      expect(await client.creatorStatus(taskId: taskId), isEmpty);

      // Cookies
      final cookies = await client.getCookies();
      expect(cookies.length, 2);
      await client.setCookies([
        {'name': 'sid', 'domain': 'example.org', 'path': '/', 'value': 'abc', 'expirationDate': 0},
      ]);
      expect((await client.getCookies()).single['name'], 'sid');

      // Directory browser & misc app endpoints
      final dirs = await client.getDirectoryContent('/downloads', mode: 'dirs');
      expect(dirs, contains('/downloads/linux'));
      expect(await client.getFreeSpaceAtPath('/downloads'), greaterThan(0));
      final processInfo = await client.processInfo();
      expect(processInfo['launch_time'], isA<int>());
      expect(await client.rotateApiKey(), isNotEmpty);
      await client.deleteApiKey();
      final export = await client.exportTorrent((await client.syncMainData(0))['torrents'].keys.first.toString());
      expect(export, isNotEmpty);

      // Add category with share limits (API 2.16.2)
      await client.createCategory(name: 'QA', savePath: '/downloads/qa', ratioLimit: 1.5, seedingTimeLimit: 60, inactiveSeedingTimeLimit: -1, shareLimitsMode: 'MatchAll', shareLimitAction: 'Stop', supportsLimits: true);
      final categories = await client.categories();
      expect(categories['QA']!['shareLimitsMode'], 'MatchAll');
      await client.removeCategories(['QA']);
    });
  });

  group('Version compatibility', () {
    test('uses resume/pause and paused= on qBittorrent 4.6', () async {
      final requests = <({String method, String path, String body, Map<String, String> headers})>[];
      final server = await shelf_io.serve((request) async {
        final path = '/${request.url.path}';
        final body = await request.readAsString();
        requests.add((method: request.method, path: request.url.path, body: body, headers: Map<String, String>.from(request.headers)));
        switch (path) {
          case '/api/v2/auth/login':
            return shelf.Response.ok('Ok.', headers: {'set-cookie': 'QBT_SID_8080=legacy-cookie; Path=/; HttpOnly'});
          case '/api/v2/app/version':
            return shelf.Response.ok('v4.6.7');
          case '/api/v2/app/webapiVersion':
            return shelf.Response.ok('2.8.3');
          case '/api/v2/app/buildInfo':
            return shelf.Response.ok('{"qt":"5.15.2","libtorrent":"1.2.19","boost":"1.81","openssl":"3.0.0","bitness":64}', headers: {'content-type': 'application/json'});
          case '/api/v2/sync/maindata':
            return shelf.Response.ok('{"rid":1,"full_update":true,"torrents":{},"server_state":{}}', headers: {'content-type': 'application/json'});
          case '/api/v2/torrents/add':
            return shelf.Response.ok('Ok.');
          default:
            return shelf.Response.ok('');
        }
      }, InternetAddress.loopbackIPv4, 0);

      final client = QbtClient(
        profile: Profile(id: 'legacy', name: 'Legacy', baseUrl: 'http://127.0.0.1:${server.port}', username: 'admin'),
        secret: const SecretBundle(password: 'secret'),
      );
      await client.login();
      final caps = await client.fetchCapabilities();
      expect(caps.useStartStop, isFalse);
      await client.syncMainData(0);
      await client.stopTorrents(['abc']);
      await client.startTorrents(['abc']);
      final add = await client.addTorrent(urls: ['magnet:?xt=urn:btih:abc'], stopped: true);
      expect(add.added, 1);
      await client.logout();

      final getPaths = requests.map((r) => r.path).toList();
      expect(getPaths, containsAll(['api/v2/torrents/pause', 'api/v2/torrents/resume']));
      expect(getPaths, isNot(contains('api/v2/torrents/stop')));
      final addRequest = requests.firstWhere((r) => r.path == 'api/v2/torrents/add');
      expect(Uri.splitQueryString(addRequest.body), containsPair('paused', 'true'));
      expect(Uri.splitQueryString(addRequest.body).containsKey('stopped'), isFalse);
      final syncRequest = requests.firstWhere((r) => r.path == 'api/v2/sync/maindata');
      expect(syncRequest.headers['cookie'], contains('QBT_SID_8080=legacy-cookie'));
      expect(syncRequest.headers['referer'], 'http://127.0.0.1:${server.port}/');
      expect(syncRequest.headers['origin'], 'http://127.0.0.1:${server.port}');
      await server.close();
    });

    test('handles 204 login and structured add responses (5.2+)', () async {
      final server = await shelf_io.serve((request) async {
        final path = '/${request.url.path}';
        await request.readAsString();
        switch (path) {
          case '/api/v2/auth/login':
            return shelf.Response(204, headers: {'set-cookie': 'SID=new-style; Path=/'});
          case '/api/v2/app/version':
            return shelf.Response.ok('v5.2.0');
          case '/api/v2/app/webapiVersion':
            return shelf.Response.ok('2.14.0');
          case '/api/v2/app/buildInfo':
            return shelf.Response.ok('{}', headers: {'content-type': 'application/json'});
          case '/api/v2/torrents/add':
            return shelf.Response(202, body: '{"success_count":2,"pending_count":1,"failure_count":1,"added_torrent_ids":["a","b"]}', headers: {'content-type': 'application/json'});
          default:
            return shelf.Response.ok('{}', headers: {'content-type': 'application/json'});
        }
      }, InternetAddress.loopbackIPv4, 0);

      final client = QbtClient(
        profile: Profile(id: 'new', name: 'New', baseUrl: 'http://127.0.0.1:${server.port}', username: 'admin'),
        secret: const SecretBundle(password: 'secret'),
      );
      await client.login();
      final caps = await client.fetchCapabilities();
      expect(caps.supportsStructuredAddResponse, isTrue);
      final result = await client.addTorrent(urls: ['magnet:?xt=urn:btih:a', 'magnet:?xt=urn:btih:b']);
      expect(result.added, 2);
      expect(result.pending, 1);
      expect(result.failed, 1);
      expect(result.ids, ['a', 'b']);
      await server.close();
    });

    test('maps wrong login status 401 and banned 403', () async {
      var mode = '401';
      final server = await shelf_io.serve((request) async {
        await request.readAsString();
        if (request.url.path == 'api/v2/auth/login') {
          if (mode == '401') return shelf.Response(401, body: 'Unauthorized');
          return shelf.Response(403, body: '{"retry_after":30,"message":"banned"}', headers: {'content-type': 'application/json'});
        }
        return shelf.Response(404);
      }, InternetAddress.loopbackIPv4, 0);
      final client = QbtClient(profile: Profile(id: 'x', name: 'x', baseUrl: 'http://127.0.0.1:${server.port}'), secret: const SecretBundle(password: 'bad'));
      await expectLater(client.login(), throwsA(isA<QbtException>().having((e) => e.kind, 'kind', QbtErrorKind.auth)));
      mode = '403';
      await expectLater(
        client.login(),
        throwsA(isA<QbtException>().having((e) => e.kind, 'kind', QbtErrorKind.banned).having((e) => e.message, 'message', contains('30s'))),
      );
      await server.close();
    });
  });
}
