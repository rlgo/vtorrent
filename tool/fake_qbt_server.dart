// A deterministic, in-memory qBittorrent Web API simulator used for local
// development, UI previews and contract-style client tests.
//
// Run with: dart run tool/fake_qbt_server.dart --port 8088
// Login:    admin / adminadmin
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:vtorrent3/features/preferences/preference_schema.dart';

class FakeQbtServer {
  FakeQbtServer({this.port = 8088});

  final int port;
  HttpServer? _server;
  int get boundPort => _server?.port ?? port;

  final String username = 'admin';
  final String password = 'adminadmin';
  static const sessionCookie = 'SID=fake-session-42';
  static const appVersion = 'v5.3.1';
  static const webApiVersion = '2.16.2';

  final _random = math.Random(42);
  final List<_FakeTorrent> _torrents = [];
  final Map<String, dynamic> _prefs = {};
  final Map<String, Map<String, dynamic>> _fileOverrides = {};
  final Map<String, Map<String, String>> _fileRenames = {};
  bool _altEnabled = false;
  bool _sessionRunning = true;
  int _dlLimit = 0;
  int _upLimit = 0;
  int _rid = 0;
  Set<String> _lastSentHashes = {};
  int _syncCalls = 0;
  int _nextJobId = 1;
  int _nextTaskId = 1;
  int _logTick = 0;
  final List<Map<String, dynamic>> _searchPlugins = [];
  final List<Map<String, dynamic>> _searchJobs = [];
  final List<Map<String, dynamic>> _searchResults = [];
  final Map<String, dynamic> _rssRoot = {};
  final Map<String, Map<String, dynamic>> _rssRules = {};
  final List<Map<String, dynamic>> _cookies = [];
  final Map<String, Map<String, dynamic>> _creatorTasks = {};
  final List<Map<String, dynamic>> _mainLog = [];
  final List<Map<String, dynamic>> _peerLog = [];
  final Map<String, Map<String, dynamic>> _peers = {};
  final Map<String, List<String>> _webSeeds = {};

  Future<int> start() async {
    _seed();
    final handler = const shelf.Pipeline().addHandler(_handle);
    _server = await shelf_io.serve(handler, InternetAddress.loopbackIPv4, port);
    return _server!.port;
  }

  Future<void> close() async {
    await _server?.close(force: true);
    _server = null;
  }

  // ---------------------------------------------------------------------------
  // HTTP plumbing
  // ---------------------------------------------------------------------------

  shelf.Response _json(Object? body, {int status = 200}) => shelf.Response(status, body: jsonEncode(body), headers: {'content-type': 'application/json; charset=utf-8'});

  shelf.Response _text(String body, {int status = 200, Map<String, String>? headers}) => shelf.Response(status, body: body, headers: {'content-type': 'text/plain; charset=utf-8', ...?headers});

  shelf.Response _empty({int status = 200, Map<String, String>? headers}) => shelf.Response(status, headers: headers);

  Future<shelf.Response> _handle(shelf.Request request) async {
    final path = '/${request.url.path}';
    final bytes = await request.read().expand((chunk) => chunk).toList();
    final body = utf8.decode(bytes, allowMalformed: true);
    final query = request.url.queryParameters;
    final contentType = request.headers['content-type'] ?? '';
    final params = <String, String>{...query};
    if (contentType.contains('application/x-www-form-urlencoded')) {
      params.addAll(Uri.splitQueryString(body, encoding: utf8));
    }
    try {
      if (!path.startsWith('/api/v2/')) return _text('Not found', status: 404);
      final action = path.substring('/api/v2'.length);

      if (action == '/auth/login') {
        final user = params['username'] ?? '';
        final pass = params['password'] ?? '';
        if (user == username && pass == password) {
          return _text('Ok.', headers: {'set-cookie': '$sessionCookie; Path=/; HttpOnly'});
        }
        return _text('Fails.', status: 200);
      }

      // All other endpoints require the session cookie.
      final cookie = request.headers['cookie'] ?? '';
      if (!cookie.contains('SID=fake-session-42')) {
        return _text('Forbidden', status: 403);
      }

      if (request.method == 'GET') return _handleGet(action, query);
      return _handlePost(action, params, contentType, body, bytes);
    } catch (e, st) {
      stderr.writeln('Fake server error for $path: $e\n$st');
      return _text('Internal error: $e', status: 500);
    }
  }

  shelf.Response _handleGet(String action, Map<String, String> query) {
    switch (action) {
      case '/app/version':
        return _text(appVersion);
      case '/app/webapiVersion':
        return _text(webApiVersion);
      case '/app/buildInfo':
        return _json({'qt': '6.10.1', 'libtorrent': '2.0.11', 'boost': '1.88.0', 'openssl': '3.6.0', 'bitness': 64});
      case '/app/preferences':
        return _json(_prefs);
      case '/app/defaultSavePath':
        return _text('/downloads');
      case '/app/processInfo':
        return _json({'launch_time': DateTime.now().subtract(const Duration(hours: 27, minutes: 14)).millisecondsSinceEpoch ~/ 1000});
      case '/app/getDirectoryContent':
        final dir = query['dirPath'] ?? '/';
        return _json(_directories(dir));
      case '/app/getFreeSpaceAtPath':
        return _text('${_freeSpace()}');
      case '/app/cookies':
        return _json(_cookies);
      case '/sync/maindata':
        return _json(_syncData(int.tryParse(query['rid'] ?? '0') ?? 0));
      case '/sync/torrentPeers':
        final hash = query['hash'] ?? '';
        return _json({'rid': 1, 'peers': _peers[hash] ?? const {}, 'peers_removed': []});
      case '/transfer/info':
        return _json(_transferInfo());
      case '/transfer/getSpeedLimits':
        return _json({'up_limit': _upLimit, 'dl_limit': _dlLimit, 'alt_up_limit': (_prefs['alt_up_limit'] as num? ?? 10240) * 1024, 'alt_dl_limit': (_prefs['alt_dl_limit'] as num? ?? 10240) * 1024});
      case '/torrents/properties':
        return _json(_properties(query['hash'] ?? ''));
      case '/torrents/files':
        return _json(_filesFor(query['hash'] ?? ''));
      case '/torrents/trackers':
        return _json(_trackersFor(query['hash'] ?? ''));
      case '/torrents/webseeds':
        return _json(_webSeeds[query['hash']] ?? const <String>[]);
      case '/torrents/pieceStates':
        return _json(_pieceStates(_find(query['hash'] ?? '')));
      case '/torrents/pieceAvailability':
        return _json(List<int>.filled(_pieceStates(_find(query['hash'] ?? '')).length, 4));
      case '/torrents/categories':
        return _json(_categories());
      case '/torrents/tags':
        return _json(_allTags());
      case '/torrents/export':
        final t = _find(query['hash'] ?? '');
        return shelf.Response.ok(utf8.encode('d8:announce20:http://fake.tracker4:infod4:name${t?.name.length ?? 0}:${t?.name ?? ''}ee'), headers: {'content-type': 'application/x-bittorrent'});
      case '/torrents/downloadFile':
        final hash = query['hash'] ?? '';
        final file = query['file'] ?? '';
        final t = _find(hash);
        final exists = t != null && _filesFor(hash).any((f) => (f['name'] ?? '').toString() == file);
        if (!exists) return shelf.Response.notFound('File not found');
        final bytes = List<int>.generate(256 * 1024, (i) => i & 0xff);
        return shelf.Response.ok(bytes, headers: {'content-type': 'application/octet-stream', 'content-length': '${bytes.length}'});
      case '/log/main':
        final last = int.tryParse(query['last_known_id'] ?? '-1') ?? -1;
        _logTick++;
        if (_logTick % 4 == 0) _appendLog('Peer listener: accepted incoming connection from 203.0.113.${10 + (_logTick % 200)}');
        return _json(_mainLog.where((e) => (e['id'] as int) > last).toList());
      case '/log/peers':
        final last = int.tryParse(query['last_known_id'] ?? '-1') ?? -1;
        return _json(_peerLog.where((e) => (e['timestamp'] as int) > last).toList());
      case '/search/plugins':
        return _json(_searchPlugins);
      case '/search/status':
        _tickSearchJobs();
        final id = int.tryParse(query['id'] ?? '');
        final jobs = _searchJobs.where((j) => id == null || j['id'] == id).map((j) => {'id': j['id'], 'status': j['status'], 'total': j['total'], 'pattern': j['pattern'], 'category': j['category'], 'plugins': j['plugins']}).toList();
        return _json(jobs);
      case '/search/results':
        final id = int.tryParse(query['id'] ?? '');
        final job = _searchJobs.where((j) => j['id'] == id).firstOrNull;
        final limit = int.tryParse(query['limit'] ?? '') ?? 0;
        final offset = int.tryParse(query['offset'] ?? '') ?? 0;
        final list = _searchResults.skip(math.max(0, offset)).take(limit <= 0 ? _searchResults.length : limit).toList();
        return _json({'results': list, 'status': job?['status'] ?? 'Stopped', 'total': _searchResults.length});
      case '/rss/items':
        return _json(_rssRoot);
      case '/rss/rules':
        return _json(_rssRules);
      case '/rss/matchingArticles':
        return _json(_matchingArticles(query['ruleName'] ?? ''));
      case '/torrentcreator/status':
        _tickCreatorTasks();
        final id = query['taskID'];
        final tasks = _creatorTasks.values.where((t) => id == null || id.isEmpty || t['taskID'] == id).map((t) => Map<String, dynamic>.from(t)..removeWhere((k, _) => k.startsWith('_'))).toList();
        return _json(tasks);
      case '/torrentcreator/torrentFile':
        final id = query['taskID'] ?? '';
        return shelf.Response.ok(utf8.encode('fake-torrent-$id'), headers: {'content-type': 'application/x-bittorrent'});
      default:
        return _text('Not Found', status: 404);
    }
  }

  shelf.Response _handlePost(String action, Map<String, String> params, String contentType, String body, List<int> bytes) {
    final hashes = (params['hashes'] ?? '').split('|').where((e) => e.isNotEmpty).toList();
    final targets = hashes.isEmpty ? <_FakeTorrent>[] : _torrents.where((t) => hashes.contains(t.hash)).toList();
    switch (action) {
      case '/auth/logout':
        return _empty();
      case '/app/setPreferences':
        final decoded = jsonDecode(params['json'] ?? '{}');
        if (decoded is Map) {
          decoded.forEach((k, v) => _prefs[k.toString()] = v);
        }
        return _empty();
      case '/app/setCookies':
        final decoded = jsonDecode(params['cookies'] ?? '[]');
        _cookies
          ..clear()
          ..addAll((decoded as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)));
        return _empty();
      case '/app/shutdown':
      case '/app/sendTestEmail':
      case '/app/deleteAPIKey':
        return _empty();
      case '/app/rotateAPIKey':
        return _text('vt_fake_${DateTime.now().millisecondsSinceEpoch}');
      case '/transfer/toggleSpeedLimitsMode':
        _altEnabled = !_altEnabled;
        return _empty();
      case '/transfer/setSpeedLimitsMode':
        _altEnabled = params['mode'] == '1' || params['mode'] == 'true';
        return _empty();
      case '/transfer/setDownloadLimit':
        _dlLimit = int.tryParse(params['limit'] ?? '0') ?? 0;
        return _empty();
      case '/transfer/setUploadLimit':
        _upLimit = int.tryParse(params['limit'] ?? '0') ?? 0;
        return _empty();
      case '/transfer/setSpeedLimits':
        _dlLimit = int.tryParse(params['dl_limit'] ?? '0') ?? 0;
        _upLimit = int.tryParse(params['up_limit'] ?? '0') ?? 0;
        _prefs['alt_dl_limit'] = (int.tryParse(params['alt_dl_limit'] ?? '0') ?? 0) ~/ 1024;
        _prefs['alt_up_limit'] = (int.tryParse(params['alt_up_limit'] ?? '0') ?? 0) ~/ 1024;
        return _empty();
      case '/transfer/pauseSession':
        _sessionRunning = false;
        return _empty();
      case '/transfer/resumeSession':
        _sessionRunning = true;
        return _empty();
      case '/transfer/banPeers':
        return _empty();
      case '/torrents/start':
      case '/torrents/resume':
        for (final t in targets) {
          t.forceStart = false;
          t.state = t.progress >= 1 ? 'uploading' : 'downloading';
        }
        return _empty();
      case '/torrents/stop':
      case '/torrents/pause':
        for (final t in targets) {
          t.state = t.progress >= 1 ? 'stoppedUP' : 'stoppedDL';
          t.dlSpeed = 0;
          t.upSpeed = 0;
        }
        return _empty();
      case '/torrents/delete':
        _torrents.removeWhere((t) => hashes.contains(t.hash));
        return _empty();
      case '/torrents/recheck':
        for (final t in targets) {
          t.state = t.progress >= 1 ? 'checkingUP' : 'checkingDL';
        }
        return _empty();
      case '/torrents/reannounce':
        return _empty();
      case '/torrents/setForceStart':
        final value = params['value'] == 'true';
        for (final t in targets) {
          t.forceStart = value;
          if (value) {
            t.state = t.progress >= 1 ? 'forcedUP' : 'forcedDL';
          } else if (!t.isStopped) {
            t.state = t.progress >= 1 ? 'uploading' : 'downloading';
          }
        }
        return _empty();
      case '/torrents/setSuperSeeding':
        for (final t in targets) {
          t.superSeeding = params['value'] == 'true';
        }
        return _empty();
      case '/torrents/setAutoManagement':
        for (final t in targets) {
          t.autoTmm = params['enable'] == 'true';
        }
        return _empty();
      case '/torrents/toggleSequentialDownload':
        for (final t in targets) {
          t.sequential = !t.sequential;
        }
        return _empty();
      case '/torrents/toggleFirstLastPiecePrio':
        for (final t in targets) {
          t.firstLast = !t.firstLast;
        }
        return _empty();
      case '/torrents/increasePrio':
      case '/torrents/decreasePrio':
      case '/torrents/topPrio':
      case '/torrents/bottomPrio':
        return _empty();
      case '/torrents/setLocation':
        for (final t in targets) {
          t.savePath = params['location'] ?? t.savePath;
        }
        return _empty();
      case '/torrents/rename':
        final t = _find(params['hash'] ?? '');
        if (t != null) t.name = params['name'] ?? t.name;
        return _empty();
      case '/torrents/setCategory':
        for (final t in targets) {
          t.category = params['category'] ?? '';
        }
        return _empty();
      case '/torrents/addTags':
        for (final t in targets) {
          final add = (params['tags'] ?? '').split(',').map((e) => e.trim()).where((e) => e.isNotEmpty);
          for (final tag in add) {
            if (!t.tags.contains(tag)) t.tags.add(tag);
          }
        }
        return _empty();
      case '/torrents/removeTags':
        for (final t in targets) {
          t.tags.removeWhere((tag) => (params['tags'] ?? '').split(',').contains(tag));
        }
        return _empty();
      case '/torrents/createTags':
        return _empty();
      case '/torrents/deleteTags':
        final remove = (params['tags'] ?? '').split(',').toSet();
        for (final t in _torrents) {
          t.tags.removeWhere(remove.contains);
        }
        return _empty();
      case '/torrents/setComment':
        for (final t in targets) {
          t.comment = params['comment'] ?? '';
        }
        return _empty();
      case '/torrents/setDownloadLimit':
        for (final t in targets) {
          t.dlLimit = int.tryParse(params['limit'] ?? '0') ?? 0;
        }
        return _empty();
      case '/torrents/setUploadLimit':
        for (final t in targets) {
          t.upLimit = int.tryParse(params['limit'] ?? '0') ?? 0;
        }
        return _empty();
      case '/torrents/setShareLimits':
        for (final t in targets) {
          t.ratioLimit = double.tryParse(params['ratioLimit'] ?? '-2') ?? -2;
          t.seedingTimeLimit = int.tryParse(params['seedingTimeLimit'] ?? '-2') ?? -2;
          t.inactiveSeedingTimeLimit = int.tryParse(params['inactiveSeedingTimeLimit'] ?? '-2') ?? -2;
          t.shareLimitAction = params['shareLimitAction'] ?? 'Default';
          t.shareLimitsMode = params['shareLimitsMode'] ?? 'Default';
        }
        return _empty();
      case '/torrents/filePrio':
        final hash = params['hash'] ?? '';
        final ids = (params['id'] ?? '').split('|').map((e) => int.tryParse(e)).whereType<int>().toList();
        final prio = int.tryParse(params['priority'] ?? '1') ?? 1;
        final map = _fileOverrides.putIfAbsent(hash, () => {});
        for (final id in ids) {
          map['$id'] = prio;
        }
        return _empty();
      case '/torrents/addTrackers':
        final t = _find(params['hash'] ?? '');
        if (t != null) {
          final urls = (params['urls'] ?? '').split(RegExp(r'[\r\n]+')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
          t.extraTrackers.addAll(urls);
          if (t.tracker.isEmpty && urls.isNotEmpty) t.tracker = urls.first;
        }
        return _empty();
      case '/torrents/editTracker':
        final t = _find(params['hash'] ?? '');
        if (t != null) {
          final oldUrl = params['origUrl'] ?? params['url'] ?? '';
          final newUrl = params['newUrl'] ?? '';
          t.extraTrackers = t.extraTrackers.map((e) => e == oldUrl ? newUrl : e).toList();
          if (t.tracker == oldUrl) t.tracker = newUrl;
        }
        return _empty();
      case '/torrents/removeTrackers':
        final t = _find(params['hash'] ?? '');
        if (t != null && t.hash.isNotEmpty) {
          final remove = (params['urls'] ?? '').split('|').toSet();
          // Remove from the details trackers by adding to a hidden list; handled in _trackersFor via removed set.
          // Simpler: remember in extraTrackers as negative entries is overkill; filter using a dedicated map.
          _removedTrackers.putIfAbsent(t.hash, () => {}).addAll(remove);
        }
        return _empty();
      case '/torrents/addPeers':
        return _empty();
      case '/torrents/renameFile':
      case '/torrents/renameFolder':
        final hash = params['hash'] ?? '';
        final oldPath = params['oldPath'] ?? '';
        final newPath = params['newPath'] ?? '';
        if (hash.isNotEmpty && oldPath.isNotEmpty && newPath.isNotEmpty) {
          _fileRenames.putIfAbsent(hash, () => {})[oldPath] = newPath;
        }
        return _empty();
      case '/torrents/addWebSeeds':
        final hash = params['hash'] ?? '';
        final urls = (params['urls'] ?? '').split(RegExp(r'[\r\n]+')).map((e) => e.trim()).where((e) => e.isNotEmpty);
        final list = _webSeeds.putIfAbsent(hash, () => []);
        for (final url in urls) {
          if (!list.contains(url)) list.add(url);
        }
        return _empty();
      case '/torrents/removeWebSeeds':
        final hash = params['hash'] ?? '';
        final urls = (params['urls'] ?? '').split(RegExp(r'[\r\n]+')).map((e) => e.trim()).toSet();
        _webSeeds[hash]?.removeWhere(urls.contains);
        return _empty();
      case '/torrents/createCategory':
        _categoriesMap[params['category'] ?? ''] = {
          'savePath': params['savePath'] ?? '',
          'ratioLimit': double.tryParse(params['ratioLimit'] ?? '-2') ?? -2,
          'seedingTimeLimit': int.tryParse(params['seedingTimeLimit'] ?? '-2') ?? -2,
          'inactiveSeedingTimeLimit': int.tryParse(params['inactiveSeedingTimeLimit'] ?? '-2') ?? -2,
          'shareLimitsMode': params['shareLimitsMode'] ?? 'Default',
          'shareLimitAction': params['shareLimitAction'] ?? 'Default',
        };
        return _empty();
      case '/torrents/editCategory':
        final name = params['category'] ?? '';
        final existing = _categoriesMap[name] ?? <String, dynamic>{};
        _categoriesMap[name] = {
          ...existing,
          'savePath': params['savePath'] ?? existing['savePath'] ?? '',
          if (params.containsKey('ratioLimit')) 'ratioLimit': double.tryParse(params['ratioLimit']!) ?? -2,
          if (params.containsKey('seedingTimeLimit')) 'seedingTimeLimit': int.tryParse(params['seedingTimeLimit']!) ?? -2,
          if (params.containsKey('inactiveSeedingTimeLimit')) 'inactiveSeedingTimeLimit': int.tryParse(params['inactiveSeedingTimeLimit']!) ?? -2,
          if (params.containsKey('shareLimitsMode')) 'shareLimitsMode': params['shareLimitsMode'],
          if (params.containsKey('shareLimitAction')) 'shareLimitAction': params['shareLimitAction'],
        };
        return _empty();
      case '/torrents/removeCategories':
        for (final name in (params['categories'] ?? '').split('\n')) {
          _categoriesMap.remove(name);
        }
        for (final t in _torrents) {
          if (t.category == params['categories']) t.category = '';
        }
        return _empty();
      case '/torrents/add':
        final isMultipart = contentType.contains('multipart/form-data');
        var name = 'Newly added torrent';
        var category = params['category'] ?? '';
        var paused = params['paused'] == 'true' || params['stopped'] == 'true';
        var count = 1;
        if (isMultipart) {
          final names = RegExp(r'filename="([^"]+)"').allMatches(body).map((m) => m.group(1)).where((e) => e != null && e.isNotEmpty).cast<String>().toList();
          final urlMatches = RegExp(r'name="urls"\r?\n\r?\n([^\r\n]+)').firstMatch(body)?.group(1) ?? '';
          final urls = urlMatches.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
          count = math.max(1, names.length + urls.length);
          if (names.isNotEmpty) name = names.first.replaceAll('.torrent', '');
          if (urls.isNotEmpty) {
            final dn = RegExp(r'[?&]dn=([^&]+)').firstMatch(urls.first)?.group(1);
            if (dn != null) name = Uri.decodeComponent(dn.replaceAll('+', ' '));
          }
          final catMatch = RegExp(r'name="category"\r?\n\r?\n([^\r\n]*)').firstMatch(body)?.group(1);
          if (catMatch != null) category = catMatch.trim();
          paused = RegExp(r'name="(?:stopped|paused)"\r?\n\r?\ntrue').hasMatch(body);
        } else {
          final urls = (params['urls'] ?? '').split('\n').where((e) => e.trim().isNotEmpty).toList();
          count = math.max(1, urls.length);
          if (urls.isNotEmpty) {
            final dn = RegExp(r'[?&]dn=([^&]+)').firstMatch(urls.first)?.group(1);
            name = dn != null ? Uri.decodeComponent(dn.replaceAll('+', ' ')) : 'Torrent from ${Uri.tryParse(urls.first)?.host ?? 'URL'}';
          }
        }
        for (var i = 0; i < count; i++) {
          final t = _FakeTorrent(
            hash: _newHash(),
            name: count == 1 ? name : '$name (${i + 1})',
            category: category,
            tags: (params['tags'] ?? '').split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
            state: paused ? 'stoppedDL' : 'downloading',
            progress: 0.002,
          );
          final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
          t.addedOn = now;
          t.savePath = (params['savepath'] ?? params['save_path'] ?? '/downloads').trim().isEmpty ? '/downloads' : (params['savepath'] ?? '/downloads');
          t.tracker = 'https://tracker.example/announce';
          t.size = 512 * 1024 * 1024 + _random.nextInt(2 * 1024 * 1024 * 1024);
          _torrents.insert(0, t);
        }
        return _text('Ok.');
      case '/search/start':
        final pattern = params['pattern'] ?? '';
        final job = <String, dynamic>{
          'id': _nextJobId++,
          'status': 'Running',
          'total': 0,
          'pattern': pattern,
          'category': params['category'] ?? 'all',
          'plugins': params['plugins'] ?? 'enabled',
          '_ticks': 0,
        };
        _searchJobs.add(job);
        return _json({'id': job['id']});
      case '/search/stop':
        final id = int.tryParse(params['id'] ?? '');
        for (final j in _searchJobs.where((j) => j['id'] == id)) {
          j['status'] = 'Stopped';
          j['total'] = _searchResults.length;
        }
        return _empty();
      case '/search/delete':
        final id = int.tryParse(params['id'] ?? '');
        _searchJobs.removeWhere((j) => j['id'] == id);
        return _empty();
      case '/search/downloadTorrent':
        final url = params['torrentUrl'] ?? '';
        final dn = RegExp(r'[?&]dn=([^&]+)').firstMatch(url)?.group(1);
        final t = _FakeTorrent(hash: _newHash(), name: dn != null ? Uri.decodeComponent(dn.replaceAll('+', ' ')) : 'Search result download', state: 'downloading', progress: 0.01);
        t.addedOn = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        t.tracker = 'https://tracker.example/announce';
        _torrents.insert(0, t);
        return _empty();
      case '/search/installPlugin':
        for (final source in (params['sources'] ?? '').split('|').where((e) => e.isNotEmpty)) {
          final name = source.split('/').last.replaceAll('.py', '');
          _searchPlugins.add({'name': name, 'fullName': name, 'enabled': true, 'version': '1.0', 'url': 'https://example.org', 'supportedCategories': [{'id': 'all', 'name': 'All'}]});
        }
        return _empty();
      case '/search/uninstallPlugin':
        final names = (params['names'] ?? '').split('|').toSet();
        _searchPlugins.removeWhere((p) => names.contains(p['name']));
        return _empty();
      case '/search/enablePlugin':
        final names = (params['names'] ?? '').split('|').toSet();
        final enable = params['enable'] == 'true';
        for (final p in _searchPlugins.where((p) => names.contains(p['name']))) {
          p['enabled'] = enable;
        }
        return _empty();
      case '/search/updatePlugins':
        return _empty();
      case '/rss/addFolder':
        _rssAddFolder(params['path'] ?? '');
        return _empty();
      case '/rss/addFeed':
        _rssAddFeed(params['url'] ?? '', params['path'] ?? '');
        return _empty();
      case '/rss/setFeedURL':
        final feed = _rssNavigate(params['path'] ?? '');
        if (feed != null) feed['url'] = params['url'] ?? '';
        return _empty();
      case '/rss/setFeedRefreshInterval':
        final feed = _rssNavigate(params['path'] ?? '');
        if (feed != null) feed['refreshInterval'] = int.tryParse(params['refreshInterval'] ?? '0') ?? 0;
        return _empty();
      case '/rss/removeItem':
        _rssRemove(params['path'] ?? '');
        return _empty();
      case '/rss/moveItem':
        _rssMove(params['itemPath'] ?? '', params['destPath'] ?? '');
        return _empty();
      case '/rss/markAsRead':
        _rssMarkRead(params['itemPath'] ?? '', params['articleId']);
        return _empty();
      case '/rss/refreshItem':
        return _empty();
      case '/rss/setRule':
        final decoded = jsonDecode(params['ruleDef'] ?? '{}');
        _rssRules[params['ruleName'] ?? 'Rule'] = decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
        return _empty();
      case '/rss/removeRule':
        _rssRules.remove(params['ruleName']);
        return _empty();
      case '/rss/renameRule':
        final old = _rssRules.remove(params['ruleName']);
        if (old != null) _rssRules[params['newRuleName'] ?? 'Rule'] = old;
        return _empty();
      case '/rss/cloneRule':
        final src = _rssRules[params['sourceName']];
        if (src != null) _rssRules[params['cloneName'] ?? 'Copy'] = {'enabled': false, ...src};
        return _empty();
      case '/torrentcreator/addTask':
        final id = 'task-${_nextTaskId++}';
        _creatorTasks[id] = {
          'taskID': id,
          'sourcePath': params['sourcePath'] ?? '',
          'format': params['format'] ?? 'hybrid',
          'pieceSize': int.tryParse(params['pieceSize'] ?? '0') ?? 0,
          'status': 'Running',
          'progress': 0,
          'timeAdded': DateTime.now().millisecondsSinceEpoch ~/ 1000,
          '_ticks': 0,
        };
        return _json({'taskID': id});
      case '/torrentcreator/deleteTask':
        _creatorTasks.remove(params['taskID']);
        return _empty();
      default:
        return _text('Not Found', status: 404);
    }
  }

  // ---------------------------------------------------------------------------
  // State helpers
  // ---------------------------------------------------------------------------

  int _hashCounter = 1;
  String _newHash() {
    final n = _hashCounter++;
    return n.toRadixString(16).padLeft(40, 'a');
  }

  final Map<String, Map<String, dynamic>> _categoriesMap = {
    'Linux': {'savePath': '/downloads/linux', 'ratioLimit': -2, 'seedingTimeLimit': -2, 'inactiveSeedingTimeLimit': -2},
    'Movies': {'savePath': '/downloads/movies', 'ratioLimit': -2, 'seedingTimeLimit': -2, 'inactiveSeedingTimeLimit': -2},
    'Movies/Action': {'savePath': '/downloads/movies/action', 'ratioLimit': -2, 'seedingTimeLimit': -2, 'inactiveSeedingTimeLimit': -2},
    'Movies/Drama': {'savePath': '/downloads/movies/drama', 'ratioLimit': -2, 'seedingTimeLimit': -2, 'inactiveSeedingTimeLimit': -2},
    'Movies/4K': {'savePath': '/downloads/movies/4k', 'ratioLimit': 2.0, 'seedingTimeLimit': -1, 'inactiveSeedingTimeLimit': -2},
    'Music': {'savePath': '/downloads/music', 'ratioLimit': -2, 'seedingTimeLimit': -2, 'inactiveSeedingTimeLimit': -2},
    'Books': {'savePath': '/downloads/books', 'ratioLimit': -2, 'seedingTimeLimit': -2, 'inactiveSeedingTimeLimit': -2},
    'Software': {'savePath': '/downloads/software', 'ratioLimit': -2, 'seedingTimeLimit': -2, 'inactiveSeedingTimeLimit': -2},
  };

  final Map<String, Set<String>> _removedTrackers = {};

  void _seed() {
    _seedPreferences();
    _seedTorrents();
    _seedSearch();
    _seedRss();
    _seedLogs();
    _seedCookies();
  }

  void _seedPreferences() {
    for (final f in kPrefFields) {
      if (f.isSecret) continue;
      switch (f.kind) {
        case PrefKind.boolean:
          _prefs[f.key] = false;
        case PrefKind.integer:
          _prefs[f.key] = 0;
        case PrefKind.number:
          _prefs[f.key] = 0.0;
        case PrefKind.select:
          _prefs[f.key] = f.options.isNotEmpty ? f.options.first.value : 0;
        case PrefKind.selectString:
          _prefs[f.key] = f.options.isNotEmpty ? f.options.first.value : '';
        case PrefKind.text:
        case PrefKind.secret:
          _prefs[f.key] = '';
      }
    }
    _prefs.addAll({
      'locale': 'en',
      'save_path': '/downloads',
      'temp_path_enabled': false,
      'temp_path': '/downloads/incomplete',
      'start_paused_enabled': false,
      'create_subfolder_enabled': true,
      'auto_tmm_enabled': false,
      'incomplete_files_ext': true,
      'max_connec': 500,
      'max_connec_per_torrent': 100,
      'max_uploads': 20,
      'max_uploads_per_torrent': 4,
      'listen_port': 6881,
      'upnp': true,
      'random_port': false,
      'bittorrent_protocol': 0,
      'proxy_type': -1,
      'max_ratio_enabled': true,
      'max_ratio': 2.0,
      'max_ratio_act': 0,
      'max_seeding_time_enabled': false,
      'max_seeding_time': -1,
      'max_inactive_seeding_time_enabled': false,
      'max_inactive_seeding_time': -1,
      'share_limits_mode': 'Default',
      'queueing_enabled': true,
      'max_active_downloads': 4,
      'max_active_torrents': 8,
      'max_active_uploads': 6,
      'dont_count_slow_torrents': true,
      'dht': true,
      'pex': true,
      'lsd': true,
      'encryption': 0,
      'anonymous_mode': false,
      'scheduler_enabled': false,
      'schedule_from_hour': 1,
      'schedule_from_min': 0,
      'schedule_to_hour': 8,
      'schedule_to_min': 0,
      'scheduler_days': 1,
      'dl_limit': 0,
      'up_limit': 0,
      'alt_dl_limit': 10240,
      'alt_up_limit': 10240,
      'limit_utp_rate': true,
      'limit_tcp_overhead': false,
      'limit_lan_peers': true,
      'rss_refresh_interval': 20,
      'rss_max_articles_per_feed': 50,
      'rss_processing_enabled': true,
      'rss_auto_downloading_enabled': true,
      'rss_download_repack_proper_episodes': false,
      'rss_smart_episode_filters': 's01e01-;',
      'web_ui_address': '*',
      'web_ui_port': port,
      'web_ui_upnp': false,
      'web_ui_username': 'admin',
      'web_ui_csrf_protection_enabled': true,
      'web_ui_clickjacking_protection_enabled': true,
      'web_ui_secure_cookie_enabled': false,
      'web_ui_max_auth_fail_count': 5,
      'web_ui_ban_duration': 3600,
      'web_ui_session_timeout': 3600,
      'web_ui_host_header_validation_enabled': true,
      'web_ui_use_custom_http_headers_enabled': false,
      'bypass_local_auth': false,
      'bypass_auth_subnet_whitelist_enabled': false,
      'use_https': false,
      'alternative_webui_enabled': false,
      'dyndns_enabled': false,
      'dyndns_service': 0,
      'async_io_threads': 4,
      'checking_memory_use': 128,
      'disk_cache': -1,
      'disk_cache_ttl': 60,
      'file_pool_size': 500,
      'outgoing_ports_min': 0,
      'outgoing_ports_max': 0,
      'resolve_peer_countries': true,
      'save_resume_data_interval': 60,
      'upload_choking_algorithm': 1,
      'upload_slots_behavior': 0,
      'utp_tcp_mixed_mode': 0,
      'enable_embedded_tracker': false,
      'embedded_tracker_port': 9000,
      'recheck_completed_torrents': false,
      'max_outstanding_block_requests': 500,
      'seeding_outgoing_connections': false,
      'mail_notification_enabled': false,
      'autorun_enabled': false,
      'confirm_remove_all_tags': true,
      'confirm_remove_tracker_from_all_torrents': true,
    });
  }

  void _seedTorrents() {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final defs = <({String name, String category, List<String> tags, String state, double progress, double ratio, String tracker, String savePath})>[
      (name: 'ubuntu-24.04.3-desktop-amd64.iso', category: 'Linux', tags: ['iso', 'linux'], state: 'downloading', progress: 0.642, ratio: 0.12, tracker: 'https://releases.ubuntu.com/24.04/ubuntu-24.04.3-desktop-amd64.iso.torrent', savePath: '/downloads/linux'),
      (name: 'debian-13.1.0-amd64-netinst.iso', category: 'Linux', tags: ['iso', 'linux', 'verified'], state: 'uploading', progress: 1.0, ratio: 1.84, tracker: 'http://bttracker.debian.org:6969/announce', savePath: '/downloads/linux'),
      (name: 'Fedora-Workstation-Live-42-1.4.x86_64.iso', category: 'Linux', tags: ['iso', 'linux'], state: 'stalledDL', progress: 0.214, ratio: 0.02, tracker: 'https://torrent.fedoraproject.org:6969/announce', savePath: '/downloads/linux'),
      (name: 'Dune.Part.Two.2024.2160p.WEB-DL.DDP5.1.Atmos.DV.HDR.H.265-FLUX', category: 'Movies/4K', tags: ['4k', 'hdr', 'movies'], state: 'downloading', progress: 0.783, ratio: 0.31, tracker: 'https://tracker.example/announce', savePath: '/downloads/movies/4k'),
      (name: 'Oppenheimer.2023.1080p.BluRay.x264-SPARKS', category: 'Movies/Drama', tags: ['movies', 'bluray'], state: 'uploading', progress: 1.0, ratio: 2.37, tracker: 'udp://tracker.opentrackr.org:1337/announce', savePath: '/downloads/movies/drama'),
      (name: 'The.Bear.S04E01.1080p.ATVP.WEB-DL.DDP5.1.H.264-NTb', category: 'Movies/Action', tags: ['tv', '1080p'], state: 'queuedDL', progress: 0.0, ratio: 0.0, tracker: 'https://tracker.example/announce', savePath: '/downloads/movies/action'),
      (name: 'Severance.S02E07.2160p.ATVP.WEB-DL.DDP5.1.HDR.HEVC-NTb', category: 'Movies/4K', tags: ['tv', '4k', 'hdr'], state: 'stoppedDL', progress: 0.436, ratio: 0.08, tracker: 'https://tracker.example/announce', savePath: '/downloads/movies/4k'),
      (name: 'Dark.Side.of.the.Moon.50th.Anniversary.FLAC', category: 'Music', tags: ['flac', 'music'], state: 'stoppedUP', progress: 1.0, ratio: 3.12, tracker: 'udp://tracker.example:1337/announce', savePath: '/downloads/music'),
      (name: 'The.Pragmatic.Programmer.20th.Anniversary.epub', category: 'Books', tags: ['ebook'], state: 'uploading', progress: 1.0, ratio: 0.94, tracker: 'https://tracker.example/announce', savePath: '/downloads/books'),
      (name: 'Blender.Open.Movie.Sintel.4K.x265', category: 'Movies/Action', tags: ['4k', 'creative-commons'], state: 'downloading', progress: 0.127, ratio: 0.0, tracker: 'https://tracker.example/announce', savePath: '/downloads/movies/action'),
      (name: 'libtorrent-rasterbar-2.0.11.tar.gz', category: 'Software', tags: ['source'], state: 'uploading', progress: 1.0, ratio: 1.12, tracker: 'https://tracker.example/announce', savePath: '/downloads/software'),
      (name: 'Raspberry.Pi.OS-2026-11-19-arm64-lite.img.xz', category: 'Linux', tags: ['iso', 'linux', 'arm64'], state: 'forcedDL', progress: 0.521, ratio: 0.06, tracker: 'https://tracker.example/announce', savePath: '/downloads/linux'),
      (name: 'NASA.Artemis.II.Launch.2160p.60fps', category: 'Movies/4K', tags: ['4k', 'space'], state: 'forcedUP', progress: 1.0, ratio: 0.63, tracker: 'https://tracker.example/announce', savePath: '/downloads/movies/4k'),
      (name: 'Arch.Linux.2026.12.01.x86_64.iso', category: 'Linux', tags: ['iso', 'linux'], state: 'metaDL', progress: 0.0, ratio: 0.0, tracker: 'https://tracker.example/announce', savePath: '/downloads/linux'),
      (name: 'Proxmox.VE.9.1.iso', category: 'Software', tags: ['iso', 'homelab'], state: 'pausedDL', progress: 0.302, ratio: 0.0, tracker: 'https://tracker.example/announce', savePath: '/downloads/software'),
      (name: 'Wikipedia.Dump.enwiki.20261201.zim', category: 'Books', tags: ['archive', 'knowledge'], state: 'error', progress: 0.017, ratio: 0.0, tracker: 'https://tracker.example/announce', savePath: '/downloads/books'),
      (name: 'RustRover-2026.3.dmg', category: 'Software', tags: ['dev-tools'], state: 'checkingUP', progress: 0.91, ratio: 0.42, tracker: 'https://tracker.example/announce', savePath: '/downloads/software'),
      (name: 'Live.At.Pompeii.1972.Remaster.24bit.FLAC', category: 'Music', tags: ['flac', 'music'], state: 'stalledUP', progress: 1.0, ratio: 1.46, tracker: 'udp://tracker.example:1337/announce', savePath: '/downloads/music'),
    ];
    for (var i = 0; i < defs.length; i++) {
      final d = defs[i];
      final t = _FakeTorrent(
        hash: _newHash(),
        name: d.name,
        category: d.category,
        tags: [...d.tags],
        state: d.state,
        progress: d.progress,
        ratio: d.ratio,
        tracker: d.tracker,
      )
        ..savePath = d.savePath
        ..size = (350 + (i * 7331) % 18000) * 1024 * 1024
        ..addedOn = now - (i + 1) * 3700 - 1200
        ..completionOn = d.progress >= 1 ? now - (i + 1) * 1800 : 0
        ..extraTrackers = ['https://backup.tracker.example/announce']
        ..comment = i % 4 == 0 ? 'Demo torrent for vTorrent development' : ''
        ..numSeeds = (i * 7 + 3) % 42
        ..numComplete = 12 + (i * 13) % 120
        ..numLeechers = (i * 5 + 1) % 24
        ..numIncomplete = 18 + (i * 11) % 90
        ..forceStart = d.state.startsWith('forced')
        ..sequential = i == 3
        ..firstLast = i == 12
        ..autoTmm = d.category.startsWith('Movies/')
        ..superSeeding = false
        ..dlLimit = i == 0 ? 5 * 1024 * 1024 : 0
        ..upLimit = 0
        ..seedingTime = d.progress >= 1 ? 86400 + i * 4000 : 0
        ..ratioLimit = i == 3 ? 2.0 : -2
        ..seedingTimeLimit = -2
        ..inactiveSeedingTimeLimit = -2
        ..shareLimitAction = 'Default'
        ..shareLimitsMode = 'Default'
        ..errorDetail = d.state == 'error' ? 'File write error: disk full?' : ''
        ..infohashV1 = _newHash()
        ..infohashV2 = 'e'.padLeft(40, '0');
      t.amountLeft = (t.size * (1 - t.progress)).round();
      t.downloaded = (t.size * t.progress).round();
      t.uploaded = (t.downloaded * t.ratio).round();
      if (d.state == 'uploading' || d.state == 'forcedUP') t.upSpeed = 180 * 1024 + _random.nextInt(1200 * 1024);
      if (d.state == 'downloading' || d.state == 'forcedDL') t.dlSpeed = 2 * 1024 * 1024 + _random.nextInt(6 * 1024 * 1024);
      if (d.state == 'metaDL') t.name = '[METADATA] ' + d.name.substring(0, 6);
      _torrents.add(t);
      final a = {'ip': '203.0.113.${11 + i}', 'port': 51413 + i, 'client': 'qBittorrent/5.3.1', 'flags': 'D X', 'flags_desc': 'D X', 'progress': 0.42 + i * 0.02, 'dl_speed': 240 * 1024, 'up_speed': 48 * 1024, 'downloaded': 42000000, 'uploaded': 12000000, 'relevance': 0.9, 'country': 'United States', 'country_code': 'US', 'connection_type': 'uTP', 'files': 12};
      final b = {'ip': '198.51.100.${21 + i}', 'port': 6881, 'client': 'libtorrent/2.0.11', 'flags': 'u', 'flags_desc': 'u', 'progress': 1.0, 'dl_speed': 0, 'up_speed': 512 * 1024, 'downloaded': 0, 'uploaded': 78000000, 'relevance': 1.0, 'country': 'Germany', 'country_code': 'DE', 'connection': 'TCP', 'host_name': 'seed-${i + 1}.example', 'files': 3};
      final c = {'ip': '192.0.2.${31 + i}', 'port': 49152, 'client': 'Transmission 4.1.0', 'flags': 'd K', 'flags_desc': 'd K', 'progress': 0.77, 'dl_speed': 96 * 1024, 'up_speed': 0, 'downloaded': 12000000, 'uploaded': 2400000, 'relevance': 0.55, 'country': 'Netherlands', 'country_code': 'NL', 'connection_type': 'uTP', 'files': 7};
      _peers[t.hash] = {'${a['ip']}:${a['port']}': a, '${b['ip']}:${b['port']}': b, '${c['ip']}:${c['port']}': c};
    }
  }

  void _seedSearch() {
    _searchPlugins.addAll([
      {'name': 'demo', 'fullName': 'Demo Tracker', 'enabled': true, 'version': '2.4', 'url': 'https://demo.example', 'supportedCategories': [{'id': 'all', 'name': 'All'}, {'id': 'movies', 'name': 'Movies'}, {'id': 'tv', 'name': 'TV'}, {'id': 'software', 'name': 'Software'}]},
      {'name': 'linuxiso', 'fullName': 'Linux ISO Index', 'enabled': true, 'version': '1.8', 'url': 'https://isos.example', 'supportedCategories': [{'id': 'all', 'name': 'All'}, {'id': 'software', 'name': 'Software'}]},
      {'name': 'bookshelf', 'fullName': 'Bookshelf', 'enabled': false, 'version': '1.2', 'url': 'https://books.example', 'supportedCategories': [{'id': 'all', 'name': 'All'}, {'id': 'books', 'name': 'Books'}]},
    ]);
    final defs = [
      ('ubuntu-24.04.3-desktop-amd64.iso', 5905580032, 184, 23, 'demo', 'https://demo.example/t/ubuntu-24.04.3.torrent', 'https://demo.example/details/1'),
      ('debian-13.1.0-amd64-DVD-1.iso', 4123168604, 96, 12, 'linuxiso', 'magnet:?xt=urn:btih:1111111111111111111111111111111111111111&dn=debian-13.1.0-amd64-DVD-1.iso', 'https://isos.example/debian-13'),
      ('Linux.Mint.22.2.Cinnamon.64bit.iso', 3145728000, 142, 19, 'linuxiso', 'magnet:?xt=urn:btih:2222222222222222222222222222222222222222&dn=Linux.Mint.22.2.Cinnamon.64bit.iso', 'https://isos.example/mint'),
      ('Dune.Part.Two.2024.2160p.WEB-DL.DDP5.1.Atmos.DV.HDR.H.265-FLUX', 16106127360, 412, 87, 'demo', 'magnet:?xt=urn:btih:3333333333333333333333333333333333333333&dn=Dune.Part.Two.2024.2160p.WEB-DL', 'https://demo.example/details/4'),
      ('Oppenheimer.2023.2160p.UHD.BluRay.REMUX.HDR.HEVC', 68719476736, 231, 64, 'demo', 'magnet:?xt=urn:btih:4444444444444444444444444444444444444444&dn=Oppenheimer.2023.2160p.UHD.BluRay.REMUX', 'https://demo.example/details/5'),
      ('The.Bear.S04E02.1080p.ATVP.WEB-DL.DDP5.1.H.264-NTb', 2147483648, 318, 41, 'demo', 'magnet:?xt=urn:btih:5555555555555555555555555555555555555555&dn=The.Bear.S04E02.1080p', 'https://demo.example/details/6'),
      ('Severance.S02E08.2160p.ATVP.WEB-DL.DDP5.1.HDR.HEVC-NTb', 4831838208, 205, 33, 'demo', 'magnet:?xt=urn:btih:6666666666666666666666666666666666666666&dn=Severance.S02E08.2160p', 'https://demo.example/details/7'),
      ('Fedora-Workstation-Live-42-1.4.x86_64.iso', 2684354560, 88, 9, 'linuxiso', 'https://isos.example/fedora-42.torrent', 'https://isos.example/fedora-42'),
      ('Arch.Linux.2026.12.01.x86_64.iso', 1468006400, 67, 5, 'linuxiso', 'magnet:?xt=urn:btih:7777777777777777777777777777777777777777&dn=Arch.Linux.2026.12.01', 'https://isos.example/arch'),
      ('Proxmox.VE.9.1.iso', 1887436800, 54, 8, 'linuxiso', 'magnet:?xt=urn:btih:8888888888888888888888888888888888888888&dn=Proxmox.VE.9.1', 'https://isos.example/proxmox'),
      ('Blade.Runner.2049.2017.1080p.BluRay.x264', 12884901888, 156, 27, 'demo', 'magnet:?xt=urn:btih:9999999999999999999999999999999999999999&dn=Blade.Runner.2049.2017.1080p', 'https://demo.example/details/11'),
      ('The.Last.of.Us.S02E03.1080p.WEB-DL.DDP5.1.H.264', 3221225472, 274, 52, 'demo', 'magnet:?xt=urn:btih:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa&dn=The.Last.of.Us.S02E03', 'https://demo.example/details/12'),
      ('Ubuntu.Server.24.04.3.LTS.amd64.iso', 2415919104, 73, 6, 'linuxiso', 'https://isos.example/ubuntu-server.torrent', 'https://isos.example/ubuntu-server'),
      ('Kali.Linux.2026.4.Installer.amd64.iso', 4294967296, 102, 14, 'linuxiso', 'magnet:?xt=urn:btih:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb&dn=Kali.Linux.2026.4', 'https://isos.example/kali'),
      ('Friends.S01.1080p.BluRay.x265.10bit', 28991029248, 188, 39, 'demo', 'magnet:?xt=urn:btih:cccccccccccccccccccccccccccccccccccccccc&dn=Friends.S01.1080p.BluRay', 'https://demo.example/details/15'),
      ('Debian.13.1.0.amd64.Netinst.iso', 734003200, 61, 4, 'linuxiso', 'magnet:?xt=urn:btih:dddddddddddddddddddddddddddddddddddddddd&dn=Debian.13.1.0.amd64.Netinst', 'https://isos.example/debian-netinst'),
    ];
    for (final d in defs) {
      _searchResults.add({
        'fileName': d.$1,
        'fileSize': d.$2,
        'nbSeeders': d.$3,
        'nbLeechers': d.$4,
        'engineName': d.$5,
        'engineFullName': d.$5 == 'demo' ? 'Demo Tracker' : 'Linux ISO Index',
        'fileUrl': d.$6,
        'descrLink': d.$7,
        'siteUrl': d.$7,
      });
    }
  }

  Map<String, dynamic> _feed(String name, String url, List<Map<String, dynamic>> articles) => {
        'uid': 'uid-${name.hashCode.abs()}',
        'url': url,
        'title': name,
        'lastBuildDate': HttpDate.format(DateTime.now().toUtc()),
        'isLoading': false,
        'hasError': false,
        'articles': articles,
      };

  Map<String, dynamic> _article(String id, String title, String description, {String torrentURL = '', String link = '', bool isRead = false, int hoursAgo = 2}) => {
        'id': id,
        'title': title,
        'author': 'Demo Feed',
        'description': description,
        'date': HttpDate.format(DateTime.now().toUtc().subtract(Duration(hours: hoursAgo))),
        'torrentURL': torrentURL,
        'link': link,
        'isRead': isRead,
      };

  void _seedRss() {
    final linuxFeed = 'https://releases.example.org/linux.rss';
    final newsFeed = 'https://news.example.org/security.rss';
    final mediaFeed = 'https://media.example.org/torrents.rss';
    final qtFeed = 'https://example.org/qbittorrent.rss';
    _rssRoot.addAll({
      'Tech': {
        'Linux Releases': _feed('Linux Releases', linuxFeed, [
          _article('lin-1', 'Ubuntu 24.04.3 LTS point release images', 'Refreshed desktop and server images with the latest security updates.', torrentURL: 'magnet:?xt=urn:btih:1010101010101010101010101010101010101010&dn=ubuntu-24.04.3-desktop-amd64.iso', link: 'https://releases.example.org/ubuntu', hoursAgo: 1),
          _article('lin-2', 'Debian 13.1 installer images', 'Updated netinst and DVD images for Debian 13.1.', torrentURL: 'magnet:?xt=urn:btih:2020202020202020202020202020202020202020&dn=debian-13.1.0-amd64-DVD-1.iso', link: 'https://releases.example.org/debian', hoursAgo: 5),
          _article('lin-3', 'Fedora Workstation 42 update 1.4', 'Live images respun with the newest kernel.', torrentURL: 'https://releases.example.org/fedora-42.torrent', link: 'https://releases.example.org/fedora', isRead: true, hoursAgo: 26),
          _article('lin-4', 'Arch Linux monthly snapshot', 'Rolling release ISO refreshed for December.', torrentURL: 'magnet:?xt=urn:btih:3030303030303030303030303030303030303030&dn=Arch.Linux.2026.12.01.x86_64.iso', link: 'https://releases.example.org/arch', isRead: true, hoursAgo: 50),
        ]),
        'Security News': _feed('Security News', newsFeed, [
          _article('sec-1', 'Quarterly security roundup', 'A look at the vulnerabilities patched across open source projects this quarter.', link: 'https://news.example.org/roundup', hoursAgo: 3),
          _article('sec-2', 'How to verify checksums before seeding', 'A practical guide to verifying downloaded images.', link: 'https://news.example.org/verify', isRead: true, hoursAgo: 30),
        ]),
      },
      'Media': {
        'Example Torrents': _feed('Example Torrents', mediaFeed, [
          _article('med-1', 'Dune: Part Two — 4K HDR release', '2160p WEB-DL with Dolby Vision and Atmos audio.', torrentURL: 'magnet:?xt=urn:btih:4040404040404040404040404040404040404040&dn=Dune.Part.Two.2024.2160p', link: 'https://media.example.org/dune', hoursAgo: 2),
          _article('med-2', 'Severance S02E08 — 2160p', 'Season two continues with a 4K HDR release.', torrentURL: 'magnet:?xt=urn:btih:5050505050505050505050505050505050505050&dn=Severance.S02E08.2160p', link: 'https://media.example.org/severance', hoursAgo: 7),
          _article('med-3', 'NASA Artemis II launch — 60fps 4K', 'Public domain launch footage in 4K 60fps.', torrentURL: 'magnet:?xt=urn:btih:6060606060606060606060606060606060606060&dn=NASA.Artemis.II.Launch.2160p.60fps', link: 'https://media.example.org/artemis', isRead: true, hoursAgo: 20),
        ]),
      },
      'qBittorrent Releases': _feed('qBittorrent Releases', qtFeed, [
        _article('qbt-1', 'qBittorrent 5.3.1 released', 'Bug fixes and Web API improvements. Read the full changelog on the project site.', link: 'https://www.qbittorrent.org/news', hoursAgo: 16),
        _article('qbt-2', 'Web API 2.16.2 changelog', 'Per-category share limits and new transfer controls.', link: 'https://github.com/qbittorrent/qBittorrent/wiki', isRead: true, hoursAgo: 40),
      ]),
    });
    _rssRules['Ubuntu ISOs'] = {
      'enabled': true,
      'mustContain': 'ubuntu',
      'mustNotContain': 'server',
      'useRegex': false,
      'episodeFilter': '',
      'smartFilter': false,
      'affectedFeeds': [linuxFeed],
      'ignoreDays': 0,
      'lastMatch': '',
      'addPaused': false,
      'assignedCategory': 'Linux',
      'savePath': '/downloads/linux',
      'previouslyMatchedEpisodes': <String>[],
    };
    _rssRules['4K Movies'] = {
      'enabled': false,
      'mustContain': '2160p|4K',
      'mustNotContain': 'CAM|TS',
      'useRegex': true,
      'episodeFilter': '',
      'smartFilter': false,
      'affectedFeeds': [mediaFeed],
      'ignoreDays': 7,
      'lastMatch': '',
      'addPaused': true,
      'assignedCategory': 'Movies/4K',
      'savePath': '/downloads/movies/4k',
      'previouslyMatchedEpisodes': <String>[],
    };
  }

  void _seedLogs() {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final messages = <(int, String, int)>[
      (1, 'qBittorrent v5.3.1 started', 3600),
      (2, 'qBittorrent is trying to listen on any interface port: 6881', 3600),
      (1, 'Peer ID: -qB5310-', 3600),
      (2, 'DHT support [ON]', 3599),
      (2, 'Local Peer Discovery support [ON]', 3599),
      (2, 'PeX support [ON]', 3599),
      (2, 'Anonymous mode [OFF]', 3599),
      (2, 'Encryption support [ON]', 3599),
      (1, 'Web UI: Now listening on port 8088', 3598),
      (2, 'UPnP / NAT-PMP support [ON]', 3598),
      (1, 'Options were saved successfully.', 3400),
      (2, 'Detected external IP: 203.0.113.42', 3000),
      (1, 'Added torrent: ubuntu-24.04.3-desktop-amd64.iso', 2800),
      (4, 'Tracker warning: https://tracker.example/announce — connection timed out, retrying', 1800),
      (2, 'Resumed torrent: Arch.Linux.2026.12.01.x86_64.iso', 900),
      (4, 'An I/O error occurred for torrent Wikipedia.Dump.enwiki.20261201.zim: disk full?', 300),
      (1, 'Added torrent: Dune.Part.Two.2024.2160p.WEB-DL.DDP5.1.Atmos.DV.HDR.H.265-FLUX', 120),
    ];
    for (var i = 0; i < messages.length; i++) {
      _mainLog.add({'id': i, 'message': messages[i].$2, 'timestamp': now - messages[i].$3, 'type': messages[i].$1});
    }
    final reasons = ['IP filter rule: Example blocklist', 'Manually banned peer', 'IP filter rule: Example blocklist', 'IP filter rule: Level 1 blocklist'];
    for (var i = 0; i < reasons.length; i++) {
      _peerLog.add({'ip': '198.51.100.${100 + i * 7}', 'timestamp': now - 1200 + i * 260, 'blocked': true, 'reason': reasons[i]});
    }
  }

  void _seedCookies() {
    _cookies.addAll([
      {'name': 'session', 'domain': 'tracker.example', 'path': '/', 'value': 'demo-cookie-value', 'expirationDate': DateTime.now().add(const Duration(days: 30)).millisecondsSinceEpoch ~/ 1000},
      {'name': 'uid', 'domain': '.example.org', 'path': '/', 'value': '42', 'expirationDate': 0},
    ]);
  }

  void _appendLog(String message, {int type = 2}) {
    final id = _mainLog.isEmpty ? 0 : ((_mainLog.last['id'] as int) + 1);
    _mainLog.add({'id': id, 'message': message, 'timestamp': DateTime.now().millisecondsSinceEpoch ~/ 1000, 'type': type});
    if (_mainLog.length > 300) _mainLog.removeAt(0);
  }

  // ---------------------------------------------------------------------------
  // Sync simulation
  // ---------------------------------------------------------------------------

  Map<String, dynamic> _syncData(int rid) {
    _syncCalls++;
    final full = rid == 0 || rid != _rid;
    _simulate();
    _rid++;
    final currentHashes = _torrents.map((t) => t.hash).toSet();
    final removed = full ? <String>[] : _lastSentHashes.difference(currentHashes).toList();
    _lastSentHashes = currentHashes;
    return {
      'rid': _rid,
      if (full) 'full_update': true,
      'torrents': {for (final t in _torrents) t.hash: t.toJson()},
      'torrents_removed': removed,
      'categories': _categories(),
      'categories_removed': <String>[],
      'tags': _allTags(),
      'tags_removed': <String>[],
      'server_state': _serverState(),
    };
  }

  void _simulate() {
    if (!_sessionRunning) {
      for (final t in _torrents) {
        t.dlSpeed = 0;
        t.upSpeed = 0;
      }
      return;
    }
    for (final t in _torrents) {
      final state = t.state.toLowerCase();
      if (state == 'downloading' || state == 'forceddl') {
        if (_syncCalls % 2 == 0) {
          t.progress = math.min(0.985, t.progress + 0.0006 + _random.nextDouble() * 0.0012);
        }
        t.dlSpeed = (1.2 * 1024 * 1024 + _random.nextDouble() * 7.5 * 1024 * 1024).round();
        t.upSpeed = (40 * 1024 + _random.nextDouble() * 420 * 1024).round();
        t.numSeeds = math.max(1, t.numSeeds + _random.nextInt(5) - 2);
        t.numLeechers = math.max(0, t.numLeechers + _random.nextInt(5) - 2);
      } else if (state == 'uploading' || state == 'forcedup' || state == 'stalledup') {
        t.upSpeed = state == 'stalledup' ? (_syncCalls % 3 == 0 ? (90 * 1024 + _random.nextInt(300 * 1024)) : 0) : (120 * 1024 + _random.nextDouble() * 2.2 * 1024 * 1024).round();
        t.dlSpeed = 0;
        t.ratio += t.upSpeed / (900 * 1024 * 1024);
        t.seedingTime += 2;
      } else if (state == 'checkingup') {
        if (_syncCalls % 3 == 0) t.progress = math.min(1.0, t.progress + 0.04);
        if (t.progress >= 1.0) t.state = 'stoppedUP';
      }
      t.amountLeft = math.max(0, (t.size * (1 - t.progress)).round());
      t.downloaded = (t.size * t.progress).round();
      t.uploaded = (t.downloaded * t.ratio).round();
      if (t.dlSpeed > 0) {
        t.eta = (t.amountLeft / t.dlSpeed).round();
      } else {
        t.eta = t.progress >= 1 ? 8640000 : (t.isStopped ? 8640000 : 8640000);
      }
      if (t.dlLimit > 0 && t.dlSpeed > t.dlLimit) t.dlSpeed = t.dlLimit;
      if (t.progress >= 1) t.completionOn = t.completionOn == 0 ? DateTime.now().millisecondsSinceEpoch ~/ 1000 : t.completionOn;
    }
  }

  Map<String, dynamic> _serverState() {
    final dl = _torrents.fold<int>(0, (s, t) => s + t.dlSpeed);
    final up = _torrents.fold<int>(0, (s, t) => s + t.upSpeed);
    final allTimeDl = _torrents.fold<int>(0, (s, t) => s + t.downloaded) + 412 * 1024 * 1024 * 1024;
    final allTimeUl = _torrents.fold<int>(0, (s, t) => s + t.uploaded) + 287 * 1024 * 1024 * 1024;
    return {
      'alltime_dl': allTimeDl,
      'alltime_ul': allTimeUl,
      'average_time_queue': 14,
      'connection_status': 'connected',
      'dht_nodes': 318 + (_syncCalls % 7),
      'dl_info_data': _torrents.fold<int>(0, (s, t) => s + t.downloaded),
      'dl_info_speed': dl,
      'dl_rate_limit': _dlLimit,
      'free_space_on_disk': _freeSpace(),
      'global_ratio': allTimeDl == 0 ? 0 : allTimeUl / allTimeDl,
      'queued_io_jobs': 0,
      'queueing': true,
      'read_cache_hits': 97.4,
      'read_cache_overload': 0,
      'refresh_interval': 1500,
      'total_buffered_io': 512 * 1024 * 1024,
      'total_queued_size': 0,
      'total_wasted_session': 14 * 1024 * 1024,
      'up_info_data': _torrents.fold<int>(0, (s, t) => s + t.uploaded),
      'up_info_speed': up,
      'up_rate_limit': _upLimit,
      'use_alt_speed_limits': _altEnabled,
      'write_cache_overload': 0,
      'last_external_address_v4': '203.0.113.42',
      'last_external_address_v6': '',
      'queued_tracker_announces': _syncCalls % 3,
      'request_latency': 8 + _syncCalls % 6,
      'session_state': _sessionRunning,
    };
  }

  int _freeSpace() => 1820 * 1024 * 1024 * 1024 + (_syncCalls % 5) * 1024 * 1024 * 1024;

  Map<String, dynamic> _transferInfo() {
    final s = _serverState();
    return {
      'dl_info_speed': s['dl_info_speed'],
      'up_info_speed': s['up_info_speed'],
      'dl_info_data': s['dl_info_data'],
      'up_info_data': s['up_info_data'],
      'connection_status': 'connected',
      'dht_nodes': s['dht_nodes'],
      'free_space_on_disk': s['free_space_on_disk'],
      'use_alt_speed_limits': _altEnabled,
    };
  }

  _FakeTorrent? _find(String hash) => _torrents.where((t) => t.hash == hash).firstOrNull;

  Map<String, dynamic> _categories() => {for (final e in _categoriesMap.entries) e.key: Map<String, dynamic>.from(e.value)};

  List<String> _allTags() {
    final set = <String>{};
    for (final t in _torrents) {
      set.addAll(t.tags);
    }
    set.addAll(['iso', 'linux', '4k', 'hdr', 'movies', 'tv', 'flac', 'ebook', 'archive', 'backup', 'private']);
    final list = set.toList()..sort();
    return list;
  }

  Map<String, dynamic> _properties(String hash) {
    final t = _find(hash);
    if (t == null) return {};
    return {
      'hash': t.hash,
      'name': t.name,
      'save_path': t.savePath,
      'addition_date': t.addedOn,
      'completion_date': t.completionOn,
      'comment': t.comment,
      'total_downloaded': t.downloaded,
      'total_uploaded': t.uploaded,
      'dl_speed_avg': t.dlSpeed,
      'up_speed_avg': t.upSpeed,
      'seeds': t.numSeeds,
      'seeds_total': t.numComplete,
      'peers': t.numLeechers,
      'peers_total': t.numIncomplete,
      'pieces_num': 256,
      'pieces_have': (t.progress * 256).floor(),
      'pieces_size': (t.size / 256).round(),
      'is_private': 0,
      'created_by': 'vTorrent demo data',
      'creation_date': t.addedOn - 3600,
      'availability': 4.2,
    };
  }

  List<Map<String, dynamic>> _filesFor(String hash) {
    final t = _find(hash);
    if (t == null) return [];
    final overrides = _fileOverrides[hash] ?? const <String, dynamic>{};
    final names = <String>[];
    if (t.name.toLowerCase().contains('.iso') || t.name.toLowerCase().contains('.img') || t.name.toLowerCase().contains('.dmg') || t.name.toLowerCase().contains('.zim') || t.name.toLowerCase().contains('.tar')) {
      names.add(t.name);
    } else {
      names.addAll(['${t.name}/video.mkv', '${t.name}/audio.flac', '${t.name}/subtitles/en.srt', '${t.name}/release.nfo', '${t.name}/sample.mkv']);
    }
    final renames = _fileRenames[hash] ?? const <String, String>{};
    if (renames.isNotEmpty) {
      for (var i = 0; i < names.length; i++) {
        var current = names[i];
        for (final entry in renames.entries) {
          if (current == entry.key) {
            current = entry.value;
            break;
          }
          if (current.startsWith('${entry.key}/')) {
            current = '${entry.value}/${current.substring(entry.key.length + 1)}';
            break;
          }
        }
        names[i] = current;
      }
    }
    final files = <Map<String, dynamic>>[];
    final each = t.size ~/ names.length;
    for (var i = 0; i < names.length; i++) {
      final share = i == 0 ? (t.size - each * (names.length - 1)).clamp(0, t.size) : each;
      final fileProgress = i == 0 ? t.progress : (t.progress >= 1 ? 1.0 : (t.progress * 1.15).clamp(0.0, 1.0));
      files.add({
        'index': i,
        'name': names[i],
        'size': share,
        'progress': fileProgress,
        'priority': overrides['$i'] ?? 1,
        'is_seed': t.progress >= 1,
        'piece_range': [i * 10, i * 10 + 9],
        'availability': 3.8,
      });
    }
    return files;
  }

  List<Map<String, dynamic>> _trackersFor(String hash) {
    final t = _find(hash);
    if (t == null) return [];
    final removed = _removedTrackers[hash] ?? const <String>{};
    final List<Map<String, dynamic>> list = [];
    if (t.tracker.isNotEmpty && !removed.contains(t.tracker)) {
      list.add({'url': t.tracker, 'status': t.state == 'error' ? 4 : 2, 'tier': 0, 'num_peers': t.numLeechers, 'num_seeds': t.numSeeds, 'num_leeches': t.numIncomplete, 'num_downloaded': t.numComplete, 'msg': t.state == 'error' ? 'Connection timed out' : ''});
    }
    for (final extra in t.extraTrackers.where((e) => !removed.contains(e))) {
      list.add({'url': extra, 'status': 2, 'tier': 1, 'num_peers': 4, 'num_seeds': 9, 'num_leeches': 2, 'num_downloaded': 31, 'msg': ''});
    }
    list.add({'url': '** [DHT] **', 'status': 2, 'tier': -1, 'num_peers': 0, 'num_seeds': 0, 'num_leeches': 0, 'num_downloaded': 0, 'msg': ''});
    list.add({'url': '** [PeX] **', 'status': 2, 'tier': -1, 'num_peers': 0, 'num_seeds': 0, 'num_leeches': 0, 'num_downloaded': 0, 'msg': ''});
    list.add({'url': '** [LSD] **', 'status': 2, 'tier': -1, 'num_peers': 0, 'num_seeds': 0, 'num_leeches': 0, 'num_downloaded': 0, 'msg': ''});
    return list;
  }

  List<int> _pieceStates(_FakeTorrent? t) {
    if (t == null) return [];
    final count = 256;
    final done = (t.progress * count).floor();
    return List.generate(count, (i) {
      if (i < done) return 2;
      if (i < done + 6) return 1;
      return 0;
    });
  }

  List<String> _directories(String dir) {
    if (dir.startsWith('/downloads/movies')) return ['/downloads/movies/4k', '/downloads/movies/action', '/downloads/movies/drama', '/downloads/movies/classics'];
    if (dir.startsWith('/downloads/linux')) return ['/downloads/linux/arch', '/downloads/linux/debian', '/downloads/linux/fedora'];
    if (dir.startsWith('/downloads')) return ['/downloads/books', '/downloads/linux', '/downloads/movies', '/downloads/music', '/downloads/software'];
    return ['/downloads', '/home', '/media', '/mnt', '/srv', '/tmp'];
  }

  // ---------------------------------------------------------------------------
  // Search / RSS / Creator helpers
  // ---------------------------------------------------------------------------

  void _tickSearchJobs() {
    for (final job in _searchJobs) {
      if (job['status'] == 'Running') {
        job['_ticks'] = (job['_ticks'] as int) + 1;
        job['total'] = math.min(_searchResults.length, (job['_ticks'] as int) * 7);
        if ((job['_ticks'] as int) >= 2) {
          job['status'] = 'Stopped';
          job['total'] = _searchResults.length;
        }
      }
    }
  }

  void _tickCreatorTasks() {
    for (final task in _creatorTasks.values) {
      if (task['status'] == 'Running') {
        task['_ticks'] = ((task['_ticks'] as int?) ?? 0) + 1;
        task['progress'] = math.min(100, (task['_ticks'] as int) * 34);
        if (task['progress'] == 100) {
          task['status'] = 'Finished';
          task['timeFinished'] = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        }
      }
    }
  }

  List<String> _pathParts(String path) => path.split('\\').where((e) => e.isNotEmpty).toList();

  void _rssAddFolder(String path) {
    var node = _rssRoot;
    for (final part in _pathParts(path)) {
      final existing = node[part];
      if (existing is Map<String, dynamic>) {
        node = existing;
      } else {
        final child = <String, dynamic>{};
        node[part] = child;
        node = child;
      }
    }
  }

  void _rssAddFeed(String url, String path) {
    final parts = path.isEmpty ? [Uri.tryParse(url)?.host ?? url] : _pathParts(path);
    if (parts.isEmpty) return;
    var node = _rssRoot;
    for (var i = 0; i < parts.length - 1; i++) {
      final existing = node[parts[i]];
      if (existing is Map<String, dynamic>) {
        node = existing;
      } else {
        final child = <String, dynamic>{};
        node[parts[i]] = child;
        node = child;
      }
    }
    node[parts.last] = _feed(parts.last, url, []);
  }

  Map<String, dynamic>? _rssParent(String path) {
    final parts = _pathParts(path);
    if (parts.isEmpty) return null;
    var node = _rssRoot;
    for (var i = 0; i < parts.length - 1; i++) {
      final next = node[parts[i]];
      if (next is Map<String, dynamic>) {
        node = next;
      } else {
        return null;
      }
    }
    return node;
  }

  Map<String, dynamic>? _rssNavigate(String path) {
    final parts = _pathParts(path);
    if (parts.isEmpty) return null;
    var node = _rssRoot;
    for (var i = 0; i < parts.length; i++) {
      final next = node[parts[i]];
      if (next is Map<String, dynamic>) {
        if (i == parts.length - 1) return next;
        node = next;
      } else if (next is String && i == parts.length - 1) {
        return {'url': next, 'title': parts[i], 'articles': <dynamic>[]};
      } else {
        return null;
      }
    }
    return null;
  }

  void _rssRemove(String path) {
    final parent = _rssParent(path);
    if (parent != null) parent.remove(_pathParts(path).last);
  }

  void _rssMove(String itemPath, String destPath) {
    final parent = _rssParent(itemPath);
    final parts = _pathParts(itemPath);
    if (parent == null || parts.isEmpty) return;
    final value = parent.remove(parts.last);
    if (value == null) return;
    final destParts = _pathParts(destPath);
    var node = _rssRoot;
    for (var i = 0; i < destParts.length - 1; i++) {
      final next = node[destParts[i]];
      if (next is Map<String, dynamic>) {
        node = next;
      } else {
        final child = <String, dynamic>{};
        node[destParts[i]] = child;
        node = child;
      }
    }
    node[destParts.last] = value;
  }

  void _rssMarkRead(String path, String? articleId) {
    final node = _rssNavigate(path);
    if (node == null) return;
    void mark(Map<String, dynamic> n) {
      if (n['articles'] is List) {
        for (final a in (n['articles'] as List).whereType<Map>()) {
          if (articleId == null || a['id'].toString() == articleId) a['isRead'] = true;
        }
      } else {
        for (final v in n.values) {
          if (v is Map<String, dynamic>) mark(v);
        }
      }
    }

    mark(node);
  }

  Map<String, List<String>> _matchingArticles(String ruleName) {
    final rule = _rssRules[ruleName];
    if (rule == null) return {};
    final must = (rule['mustContain'] ?? '').toString();
    final mustNot = (rule['mustNotContain'] ?? '').toString();
    final feeds = ((rule['affectedFeeds'] as List?) ?? const []).map((e) => e.toString()).toSet();
    final result = <String, List<String>>{};
    void walk(Map<String, dynamic> node, String parent) {
      for (final entry in node.entries) {
        final path = parent.isEmpty ? entry.key : '$parent\\${entry.key}';
        final value = entry.value;
        if (value is Map<String, dynamic>) {
          if (value['articles'] is List) {
            if (feeds.contains(value['url'])) {
              final names = <String>[];
              for (final a in (value['articles'] as List).whereType<Map>()) {
                final title = (a['title'] ?? '').toString();
                final okMust = must.isEmpty || (RegExp(must, caseSensitive: false).hasMatch(title));
                final okNot = mustNot.isEmpty || !(RegExp(mustNot, caseSensitive: false).hasMatch(title));
                if (okMust && okNot) names.add(title);
              }
              if (names.isNotEmpty) result[path] = names;
            }
          } else {
            walk(value, path);
          }
        }
      }
    }

    walk(_rssRoot, '');
    return result;
  }
}

class _FakeTorrent {
  _FakeTorrent({required this.hash, required this.name, this.category = '', List<String>? tags, this.state = 'downloading', this.progress = 0, this.ratio = 0, this.tracker = ''}) : tags = tags ?? [];

  final String hash;
  String name;
  String category;
  List<String> tags;
  String state;
  double progress;
  double ratio;
  String tracker;
  String savePath = '/downloads';
  int size = 0;
  int dlSpeed = 0;
  int upSpeed = 0;
  int numSeeds = 0;
  int numComplete = 0;
  int numLeechers = 0;
  int numIncomplete = 0;
  int eta = 8640000;
  int addedOn = 0;
  int completionOn = 0;
  int downloaded = 0;
  int uploaded = 0;
  int amountLeft = 0;
  int dlLimit = 0;
  int upLimit = 0;
  int seedingTime = 0;
  double ratioLimit = -2;
  int seedingTimeLimit = -2;
  int inactiveSeedingTimeLimit = -2;
  String shareLimitAction = 'Default';
  String shareLimitsMode = 'Default';
  String comment = '';
  String errorDetail = '';
  String infohashV1 = '';
  String infohashV2 = '';
  bool sequential = false;
  bool firstLast = false;
  bool autoTmm = false;
  bool forceStart = false;
  bool superSeeding = false;
  List<String> extraTrackers = [];

  bool get isStopped => state.toLowerCase().startsWith('paused') || state.toLowerCase().startsWith('stopped');

  Map<String, dynamic> toJson() => {
        'hash': hash,
        'name': name,
        'category': category,
        'tags': tags.join(', '),
        'state': state,
        'progress': progress,
        'ratio': ratio,
        'size': size,
        'total_size': size,
        'dlspeed': dlSpeed,
        'upspeed': upSpeed,
        'num_seeds': numSeeds,
        'num_complete': numComplete,
        'num_leechers': numLeechers,
        'num_incomplete': numIncomplete,
        'eta': eta,
        'added_on': addedOn,
        'completion_on': completionOn,
        'downloaded': downloaded,
        'uploaded': uploaded,
        'amount_left': amountLeft,
        'availability': 4.2,
        'dl_limit': dlLimit,
        'up_limit': upLimit,
        'seq_dl': sequential,
        'f_l_piece_prio': firstLast,
        'auto_tmm': autoTmm,
        'force_start': forceStart,
        'super_seeding': superSeeding,
        'tracker': tracker,
        'save_path': savePath,
        'comment': comment,
        'time_active': 7200,
        'seeding_time': seedingTime,
        'ratio_limit': ratioLimit,
        'seeding_time_limit': seedingTimeLimit,
        'inactive_seeding_time_limit': inactiveSeedingTimeLimit,
        'share_limit_action': shareLimitAction,
        'share_limits_mode': shareLimitsMode,
        'has_tracker_warning': state == 'error' || name.contains('Fedora'),
        'has_tracker_error': false,
        'error': errorDetail,
        'infohash_v1': infohashV1.isEmpty ? hash : infohashV1,
        'infohash_v2': infohashV2,
        'priority': isStopped || forceStart ? -1 : 1,
      };
}

Future<void> main(List<String> args) async {
  var port = 8088;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--port' && i + 1 < args.length) port = int.tryParse(args[i + 1]) ?? port;
  }
  final server = FakeQbtServer(port: port);
  final bound = await server.start();
  stdout.writeln('Fake qBittorrent Web API listening on http://127.0.0.1:$bound');
  stdout.writeln('WebUI URL: http://localhost:$bound');
  stdout.writeln('Username:  admin');
  stdout.writeln('Password:  adminadmin');
  stdout.writeln('Press Ctrl+C to stop.');
  ProcessSignal.sigint.watch().listen((_) async {
    await server.close();
    exit(0);
  });
  await Completer<void>().future;
}
