import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import '../core/errors.dart';
import '../models/profile.dart';
import 'capabilities.dart';

class AddTorrentResult {
  const AddTorrentResult({this.added = 0, this.pending = 0, this.failed = 0, this.message = '', this.ids = const []});
  final int added;
  final int pending;
  final int failed;
  final String message;
  final List<String> ids;

  bool get hasFailures => failed > 0;
}

/// Low-level client for the qBittorrent Web API v2.
///
/// Handles session cookies, the Origin/Referer header required by qBittorrent,
/// per-profile TLS exceptions, automatic re-login and structured errors.
class QbtClient {
  QbtClient({required this.profile, required this.secret, Dio? dio}) {
    _dio = dio ?? _buildDio();
  }

  final Profile profile;
  final SecretBundle secret;
  late final Dio _dio;

  String? _sessionCookie;
  bool _authenticated = false;
  Future<void>? _authFuture;
  Capabilities? _capabilities;
  HttpClient? _httpClient;

  /// Releases pooled sockets and idle connection timers owned by this client.
  void close() {
    _httpClient?.close(force: true);
    _httpClient = null;
  }

  String get baseUrl => profile.baseUrl;

  bool get _useStartStop => _capabilities?.useStartStop ?? true;

  String get _fingerprint => (profile.certFingerprint ?? '').toLowerCase().replaceAll(RegExp(r'[^a-f0-9]'), '');

  Dio _buildDio() {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..idleTimeout = const Duration(seconds: 8);
    if (profile.allowBadCert || _fingerprint.isNotEmpty) {
      client.badCertificateCallback = (cert, host, port) {
        if (_fingerprint.isNotEmpty) {
          final actual = sha256.convert(cert.der).toString();
          return actual == _fingerprint;
        }
        return true;
      };
    }
    _httpClient = client;
    final dio = Dio(BaseOptions(
      baseUrl: '${profile.baseUrl}/api/v2',
      connectTimeout: const Duration(seconds: 10),
      sendTimeout: const Duration(seconds: 60),
      receiveTimeout: const Duration(seconds: 60),
      followRedirects: false,
      validateStatus: (_) => true,
      responseType: ResponseType.plain,
    ));
    final adapter = IOHttpClientAdapter(createHttpClient: () => client);
    if (_fingerprint.isNotEmpty) {
      // badCertificateCallback only runs for invalid chains (e.g. self-signed),
      // so also validate the leaf certificate explicitly for valid chains.
      adapter.validateCertificate = (certificate, host, port) {
        if (certificate == null) return false;
        return sha256.convert(certificate.der).toString() == _fingerprint;
      };
    }
    dio.httpClientAdapter = adapter;
    return dio;
  }

  Map<String, dynamic> _headers({String? contentType}) {
    final uri = Uri.parse(profile.baseUrl);
    final headers = <String, dynamic>{
      'Accept': 'application/json, text/plain, */*',
      'User-Agent': 'vTorrent/1.0',
      'Origin': uri.origin,
      'Referer': '${profile.baseUrl}/',
    };
    if (contentType != null) headers['Content-Type'] = contentType;
    if (profile.useApiKey) {
      if (secret.apiKey.isNotEmpty) {
        headers['X-API-Key'] = secret.apiKey;
        headers['Authorization'] = 'Bearer ${secret.apiKey}';
      }
    } else if (_sessionCookie != null && _sessionCookie!.isNotEmpty) {
      headers['Cookie'] = _sessionCookie!;
    }
    return headers;
  }

  static String _encodeForm(Map<String, dynamic> fields) {
    return fields.entries.map((entry) {
      final value = entry.value;
      final stringValue = value is bool ? (value ? 'true' : 'false') : value.toString();
      return '${Uri.encodeQueryComponent(entry.key)}=${Uri.encodeQueryComponent(stringValue)}';
    }).join('&');
  }

  Future<Response<dynamic>> _raw(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Object? data,
    String? contentType,
    ResponseType? responseType,
    Duration? receiveTimeout,
  }) async {
    try {
      return await _dio.request<dynamic>(
        path,
        data: data,
        queryParameters: query?.map((k, v) => MapEntry(k, v is bool ? (v ? 'true' : 'false') : v.toString())),
        options: Options(
          method: method,
          headers: _headers(contentType: contentType),
          responseType: responseType,
          receiveTimeout: receiveTimeout,
        ),
      );
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  QbtException _mapDioError(DioException e) {
    final type = e.type;
    if (type == DioExceptionType.connectionTimeout || type == DioExceptionType.sendTimeout || type == DioExceptionType.receiveTimeout) {
      return const QbtException(QbtErrorKind.timeout, 'The server took too long to respond. Check that qBittorrent is running and reachable.', retryable: true);
    }
    if (type == DioExceptionType.badCertificate) {
      return const QbtException(QbtErrorKind.tls, 'The TLS certificate was rejected. Enable “Allow self-signed certificate” or set the correct certificate fingerprint in the connection profile.');
    }
    final error = e.error;
    if (error is HandshakeException || error is TlsException) {
      return QbtException(QbtErrorKind.tls, 'TLS handshake failed: ${_cleanMessage(error.toString())}');
    }
    if (error is SocketException || type == DioExceptionType.connectionError) {
      return QbtException(QbtErrorKind.network, 'Could not connect to ${profile.hostLabel}. Check the address, port and that the WebUI is enabled.', retryable: true, cause: error);
    }
    return QbtException(QbtErrorKind.unknown, _cleanMessage(e.message ?? e.toString()));
  }

  String _cleanMessage(String input) {
    var value = input.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (value.length > 320) value = '${value.substring(0, 320)}…';
    return value;
  }

  String _bodyText(Response<dynamic> response) {
    final data = response.data;
    if (data == null) return '';
    if (data is String) return data;
    if (data is List<int>) return utf8.decode(data, allowMalformed: true);
    return data.toString();
  }

  String _errorMessage(Response<dynamic> response) => _parseErrorMessage(_bodyText(response));

  String _parseErrorMessage(String text) {
    final raw = text.trim();
    if (raw.isEmpty) return '';
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final message = decoded['error'] ?? decoded['message'] ?? decoded['reason'];
        if (message != null) return _cleanMessage(message.toString());
      }
      if (decoded is String) return _cleanMessage(decoded);
    } catch (_) {
      // Plain text error from qBittorrent.
    }
    return _cleanMessage(raw.replaceAll(RegExp(r'<[^>]+>'), ' '));
  }

  Never _throwFor(Response<dynamic> response) => _throwForStatus(response.statusCode ?? 0, _errorMessage(response));

  Never _throwForStatus(int status, String raw) {
    final lower = raw.toLowerCase();
    final fallback = switch (status) {
      400 => 'qBittorrent rejected the parameters.',
      401 => 'Authentication is required.',
      403 => 'Access denied.',
      404 => 'The requested resource does not exist on this server.',
      405 => 'This request method is not supported by the server.',
      409 => 'qBittorrent could not complete the request.',
      _ => status >= 500 ? 'qBittorrent returned an internal error.' : 'Unexpected response (HTTP $status).',
    };
    final message = raw.isEmpty ? fallback : raw;
    QbtErrorKind kind;
    if (status == 400) {
      kind = QbtErrorKind.badRequest;
    } else if (status == 401) {
      kind = QbtErrorKind.auth;
    } else if (status == 403) {
      kind = (lower.contains('banned') || lower.contains('too many failed')) ? QbtErrorKind.banned : QbtErrorKind.forbidden;
    } else if (status == 404) {
      kind = QbtErrorKind.notFound;
    } else if (status == 409) {
      kind = QbtErrorKind.conflict;
    } else if (status >= 500) {
      kind = QbtErrorKind.server;
    } else {
      kind = QbtErrorKind.unknown;
    }
    throw QbtException(kind, message, statusCode: status, retryable: status >= 500 || status == 408 || status == 429);
  }

  String _extractCookies(Response<dynamic> response) {
    final setCookies = response.headers['set-cookie'] ?? const <String>[];
    final parts = <String>[];
    for (final header in setCookies) {
      final pair = header.split(';').first.trim();
      if (!pair.contains('=')) continue;
      final name = pair.split('=').first.trim();
      final value = pair.substring(pair.indexOf('=') + 1).trim();
      if (name.isEmpty || value.isEmpty) continue;
      // Prefer qBittorrent's session cookie, but retain any additional cookies
      // issued by a reverse proxy.
      if (parts.any((p) => p.startsWith('$name='))) continue;
      parts.add('$name=$value');
    }
    // Put the qBittorrent SID first for clarity; servers do not care about order.
    parts.sort((a, b) {
      final aSid = a.split('=').first.toUpperCase().contains('SID') ? 0 : 1;
      final bSid = b.split('=').first.toUpperCase().contains('SID') ? 0 : 1;
      return aSid.compareTo(bSid);
    });
    return parts.join('; ');
  }

  /// Authenticates and stores the session in memory. Concurrent callers share
  /// one request so a bad password can never trigger a login storm.
  Future<void> login() {
    final existing = _authFuture;
    if (existing != null) return existing;
    final future = _authenticate().whenComplete(() => _authFuture = null);
    _authFuture = future;
    return future;
  }

  Future<void> _authenticate() async {
    if (profile.useApiKey) {
      if (secret.apiKey.trim().isEmpty) {
        throw const QbtException(QbtErrorKind.auth, 'No API key is saved for this profile.');
      }
      _authenticated = true;
      return;
    }
    _authenticated = false;
    _sessionCookie = null;
    final response = await _raw(
      'POST',
      '/auth/login',
      data: _encodeForm({'username': profile.username, 'password': secret.password}),
      contentType: Headers.formUrlEncodedContentType,
    );
    final status = response.statusCode ?? 0;
    final body = _bodyText(response).trim();
    if (status == 204 || (status == 200 && body == 'Ok.')) {
      _sessionCookie = _extractCookies(response);
      _authenticated = true;
      return;
    }
    if (status == 403) {
      final retry = _retryAfter(response);
      final suffix = retry != null ? ' Try again in ${retry}s.' : ' Try again later.';
      throw QbtException(QbtErrorKind.banned, 'qBittorrent temporarily banned this IP after too many failed sign-in attempts.$suffix', statusCode: 403);
    }
    if (status == 401 || body == 'Fails.' || status == 200) {
      throw const QbtException(QbtErrorKind.auth, 'Incorrect username or password. Check the WebUI credentials in qBittorrent.', statusCode: 401);
    }
    _throwFor(response);
  }

  int? _retryAfter(Response<dynamic> response) {
    final raw = _bodyText(response).trim();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['retry_after'] is num) return (decoded['retry_after'] as num).toInt();
    } catch (_) {}
    final match = RegExp(r'(\d+)\s*seconds?', caseSensitive: false).firstMatch(raw);
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  Future<void> _ensureAuthenticated() async {
    if (_authenticated) return;
    await login();
  }

  Future<Response<dynamic>> _send(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Object? data,
    String? contentType,
    ResponseType? responseType,
    Duration? receiveTimeout,
  }) async {
    await _ensureAuthenticated();
    var retried = false;
    while (true) {
      final response = await _raw(
        method,
        path,
        query: query,
        data: data,
        contentType: contentType,
        responseType: responseType,
        receiveTimeout: receiveTimeout,
      );
      final status = response.statusCode ?? 0;
      if (!profile.useApiKey && !retried && (status == 401 || status == 403) && path != '/auth/login') {
        final raw = _bodyText(response).toLowerCase();
        if (!raw.contains('banned') && !raw.contains('too many failed')) {
          retried = true;
          _authenticated = false;
          _sessionCookie = null;
          await _ensureAuthenticated();
          continue;
        }
      }
      if (status >= 200 && status < 300) return response;
      _throwFor(response);
    }
  }

  Future<Response<dynamic>> _get(String path, {Map<String, dynamic>? query, ResponseType? responseType, Duration? receiveTimeout}) =>
      _send('GET', path, query: query, responseType: responseType, receiveTimeout: receiveTimeout);

  Future<Response<dynamic>> _post(String path, [Map<String, dynamic>? fields]) {
    if (fields == null || fields.isEmpty) {
      return _send('POST', path, data: '', contentType: Headers.formUrlEncodedContentType);
    }
    return _send('POST', path, data: _encodeForm(fields), contentType: Headers.formUrlEncodedContentType);
  }

  dynamic _decode(Response<dynamic> response) {
    final body = _bodyText(response).trim();
    if (body.isEmpty) return null;
    try {
      return jsonDecode(body);
    } catch (_) {
      throw QbtException(QbtErrorKind.parse, 'Unexpected non-JSON response from qBittorrent: ${_cleanMessage(body)}');
    }
  }

  Map<String, dynamic> _decodeMap(Response<dynamic> response) {
    final data = _decode(response);
    if (data is Map) return Map<String, dynamic>.from(data);
    if (data == null) return <String, dynamic>{};
    throw const QbtException(QbtErrorKind.parse, 'Expected a JSON object from qBittorrent.');
  }

  List<dynamic> _decodeList(Response<dynamic> response) {
    final data = _decode(response);
    if (data is List) return data;
    if (data == null) return const [];
    throw const QbtException(QbtErrorKind.parse, 'Expected a JSON array from qBittorrent.');
  }

  // ---------------------------------------------------------------------------
  // Authentication and application
  // ---------------------------------------------------------------------------

  Future<void> logout() async {
    if (profile.useApiKey || !_authenticated) return;
    try {
      await _raw('POST', '/auth/logout', data: '', contentType: Headers.formUrlEncodedContentType);
    } catch (_) {
      // Logging out is best-effort.
    }
    _authenticated = false;
    _sessionCookie = null;
  }

  Future<Capabilities> fetchCapabilities() async {
    final versionResp = await _get('/app/version');
    final apiResp = await _get('/app/webapiVersion');
    final appVersion = _bodyText(versionResp).trim();
    final apiString = _bodyText(apiResp).trim();
    var caps = Capabilities(appVersion: appVersion, webApiVersion: apiString, api: ApiVersion.parse(apiString));
    try {
      final info = _decodeMap(await _get('/app/buildInfo'));
      caps = caps.copyWith(
        qt: (info['qt'] ?? '').toString(),
        libtorrent: (info['libtorrent'] ?? '').toString(),
        boost: (info['boost'] ?? '').toString(),
        openssl: (info['openssl'] ?? '').toString(),
        bitness: (info['bitness'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      // buildInfo is optional metadata.
    }
    _capabilities = caps;
    return caps;
  }

  Future<Map<String, dynamic>> appPreferences() async => _decodeMap(await _get('/app/preferences'));

  Future<void> setAppPreferences(Map<String, dynamic> preferences) async {
    await _post('/app/setPreferences', {'json': jsonEncode(preferences)});
  }

  Future<String> defaultSavePath() async => _bodyText(await _get('/app/defaultSavePath')).trim();

  Future<Map<String, dynamic>> processInfo() async => _decodeMap(await _get('/app/processInfo'));

  Future<void> shutdown() async {
    await _post('/app/shutdown');
  }

  Future<void> sendTestEmail() async {
    await _post('/app/sendTestEmail');
  }

  Future<List<dynamic>> getDirectoryContent(String path, {String mode = 'dirs'}) async {
    return _decodeList(await _get('/app/getDirectoryContent', query: {'dirPath': path, 'mode': mode}));
  }

  Future<int> getFreeSpaceAtPath(String path) async {
    final value = _bodyText(await _get('/app/getFreeSpaceAtPath', query: {'path': path})).trim();
    return int.tryParse(value) ?? 0;
  }

  Future<List<dynamic>> getCookies() async => _decodeList(await _get('/app/cookies'));

  Future<void> setCookies(List<Map<String, dynamic>> cookies) async {
    await _post('/app/setCookies', {'cookies': jsonEncode(cookies)});
  }

  Future<String> rotateApiKey() async {
    final response = await _post('/app/rotateAPIKey');
    final text = _bodyText(response).trim();
    try {
      final decoded = jsonDecode(text);
      if (decoded is String) return decoded;
      if (decoded is Map) return (decoded['apiKey'] ?? decoded['api_key'] ?? decoded['key'] ?? text).toString();
    } catch (_) {}
    return text;
  }

  Future<void> deleteApiKey() async {
    await _post('/app/deleteAPIKey');
  }

  // ---------------------------------------------------------------------------
  // Sync and transfer info
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> syncMainData(int rid) async {
    return _decodeMap(await _get('/sync/maindata', query: {'rid': rid}, receiveTimeout: const Duration(seconds: 90)));
  }

  Future<Map<String, dynamic>> torrentPeers(String hash) async {
    return _decodeMap(await _get('/sync/torrentPeers', query: {'hash': hash, 'rid': 0}));
  }

  Future<Map<String, dynamic>> transferInfo() async => _decodeMap(await _get('/transfer/info'));

  Future<Map<String, dynamic>> getSpeedLimits() async => _decodeMap(await _get('/transfer/getSpeedLimits'));

  Future<void> setSpeedLimits({required int dlLimit, required int upLimit, required int altDlLimit, required int altUpLimit}) async {
    await _post('/transfer/setSpeedLimits', {
      'dl_limit': dlLimit,
      'up_limit': upLimit,
      'alt_dl_limit': altDlLimit,
      'alt_up_limit': altUpLimit,
    });
  }

  Future<void> setGlobalDownloadLimit(int bytesPerSecond) async {
    await _post('/transfer/setDownloadLimit', {'limit': bytesPerSecond});
  }

  Future<void> setGlobalUploadLimit(int bytesPerSecond) async {
    await _post('/transfer/setUploadLimit', {'limit': bytesPerSecond});
  }

  Future<void> toggleAltSpeedLimits() async {
    await _post('/transfer/toggleSpeedLimitsMode');
  }

  Future<void> setAltSpeedLimitsEnabled(bool enabled) async {
    await _post('/transfer/setSpeedLimitsMode', {'mode': enabled ? 1 : 0});
  }

  Future<void> pauseSession() async {
    await _post('/transfer/pauseSession');
  }

  Future<void> resumeSession() async {
    await _post('/transfer/resumeSession');
  }

  Future<void> banPeers(List<String> peers) async {
    await _post('/transfer/banPeers', {'peers': peers.join('|')});
  }

  // ---------------------------------------------------------------------------
  // Torrent list mutations
  // ---------------------------------------------------------------------------

  String _joinHashes(List<String> hashes) => hashes.join('|');

  Future<void> startTorrents(List<String> hashes) async {
    await _post(_useStartStop ? '/torrents/start' : '/torrents/resume', {'hashes': _joinHashes(hashes)});
  }

  Future<void> stopTorrents(List<String> hashes) async {
    await _post(_useStartStop ? '/torrents/stop' : '/torrents/pause', {'hashes': _joinHashes(hashes)});
  }

  Future<void> deleteTorrents(List<String> hashes, {required bool deleteFiles}) async {
    await _post('/torrents/delete', {'hashes': _joinHashes(hashes), 'deleteFiles': deleteFiles});
  }

  Future<void> recheckTorrents(List<String> hashes) async {
    await _post('/torrents/recheck', {'hashes': _joinHashes(hashes)});
  }

  Future<void> reannounceTorrents(List<String> hashes) async {
    await _post('/torrents/reannounce', {'hashes': _joinHashes(hashes)});
  }

  Future<void> increasePriority(List<String> hashes) async => _post('/torrents/increasePrio', {'hashes': _joinHashes(hashes)});
  Future<void> decreasePriority(List<String> hashes) async => _post('/torrents/decreasePrio', {'hashes': _joinHashes(hashes)});
  Future<void> topPriority(List<String> hashes) async => _post('/torrents/topPrio', {'hashes': _joinHashes(hashes)});
  Future<void> bottomPriority(List<String> hashes) async => _post('/torrents/bottomPrio', {'hashes': _joinHashes(hashes)});

  Future<void> setForceStart(List<String> hashes, bool value) async {
    await _post('/torrents/setForceStart', {'hashes': _joinHashes(hashes), 'value': value});
  }

  Future<void> setSuperSeeding(List<String> hashes, bool value) async {
    await _post('/torrents/setSuperSeeding', {'hashes': _joinHashes(hashes), 'value': value});
  }

  Future<void> setAutoManagement(List<String> hashes, bool value) async {
    await _post('/torrents/setAutoManagement', {'hashes': _joinHashes(hashes), 'enable': value});
  }

  Future<void> toggleSequentialDownload(List<String> hashes) async {
    await _post('/torrents/toggleSequentialDownload', {'hashes': _joinHashes(hashes)});
  }

  Future<void> toggleFirstLastPiecePriority(List<String> hashes) async {
    await _post('/torrents/toggleFirstLastPiecePrio', {'hashes': _joinHashes(hashes)});
  }

  Future<void> setLocation(List<String> hashes, String location) async {
    await _post('/torrents/setLocation', {'hashes': _joinHashes(hashes), 'location': location});
  }

  Future<void> renameTorrent(String hash, String name) async {
    await _post('/torrents/rename', {'hash': hash, 'name': name});
  }

  Future<void> setCategory(List<String> hashes, String category) async {
    await _post('/torrents/setCategory', {'hashes': _joinHashes(hashes), 'category': category});
  }

  Future<void> addTags(List<String> hashes, List<String> tags) async {
    await _post('/torrents/addTags', {'hashes': _joinHashes(hashes), 'tags': tags.join(',')});
  }

  Future<void> removeTags(List<String> hashes, List<String> tags) async {
    await _post('/torrents/removeTags', {'hashes': _joinHashes(hashes), 'tags': tags.join(',')});
  }

  Future<void> createTags(List<String> tags) async {
    await _post('/torrents/createTags', {'tags': tags.join(',')});
  }

  Future<void> deleteTags(List<String> tags) async {
    await _post('/torrents/deleteTags', {'tags': tags.join(',')});
  }

  Future<void> setComment(List<String> hashes, String comment) async {
    await _post('/torrents/setComment', {'hashes': _joinHashes(hashes), 'comment': comment});
  }

  Future<void> setTorrentDownloadLimit(List<String> hashes, int bytesPerSecond) async {
    await _post('/torrents/setDownloadLimit', {'hashes': _joinHashes(hashes), 'limit': bytesPerSecond});
  }

  Future<void> setTorrentUploadLimit(List<String> hashes, int bytesPerSecond) async {
    await _post('/torrents/setUploadLimit', {'hashes': _joinHashes(hashes), 'limit': bytesPerSecond});
  }

  Future<void> setShareLimits(
    List<String> hashes, {
    required double ratioLimit,
    required int seedingTimeLimit,
    required int inactiveSeedingTimeLimit,
    String shareLimitAction = 'Default',
    String shareLimitsMode = 'Default',
    bool supportsAction = true,
    bool supportsMode = true,
  }) async {
    await _post('/torrents/setShareLimits', {
      'hashes': _joinHashes(hashes),
      'ratioLimit': ratioLimit,
      'seedingTimeLimit': seedingTimeLimit,
      'inactiveSeedingTimeLimit': inactiveSeedingTimeLimit,
      if (supportsAction) 'shareLimitAction': shareLimitAction,
      if (supportsMode) 'shareLimitsMode': shareLimitsMode,
    });
  }

  Future<void> setFilePriority(String hash, List<int> ids, int priority) async {
    await _post('/torrents/filePrio', {'hash': hash, 'id': ids.join('|'), 'priority': priority});
  }

  Future<void> addTrackers(String hash, List<String> urls) async {
    await _post('/torrents/addTrackers', {'hash': hash, 'urls': urls.join('\n')});
  }

  Future<void> editTracker(String hash, String url, String newUrl, {int? tier, bool supportsTier = false}) async {
    await _post('/torrents/editTracker', {
      'hash': hash,
      if (supportsTier) 'url': url else 'origUrl': url,
      'newUrl': newUrl,
      if (supportsTier && tier != null) 'tier': tier,
    });
  }

  Future<void> removeTrackers(String hash, List<String> urls) async {
    await _post('/torrents/removeTrackers', {'hash': hash, 'urls': urls.join('|')});
  }

  Future<void> addPeers(List<String> hashes, List<String> peers) async {
    await _post('/torrents/addPeers', {'hashes': _joinHashes(hashes), 'peers': peers.join('\n')});
  }

  Future<void> renameFile(String hash, String oldPath, String newPath) async {
    await _post('/torrents/renameFile', {'hash': hash, 'oldPath': oldPath, 'newPath': newPath});
  }

  Future<void> renameFolder(String hash, String oldPath, String newPath) async {
    await _post('/torrents/renameFolder', {'hash': hash, 'oldPath': oldPath, 'newPath': newPath});
  }

  Future<void> addWebSeeds(String hash, List<String> urls) async {
    await _post('/torrents/addWebSeeds', {'hash': hash, 'urls': urls.join('\n')});
  }

  Future<void> removeWebSeeds(String hash, List<String> urls) async {
    await _post('/torrents/removeWebSeeds', {'hash': hash, 'urls': urls.join('\n')});
  }

  Future<Uint8List> exportTorrent(String hash) async {
    final response = await _get('/torrents/export', query: {'hash': hash}, responseType: ResponseType.bytes);
    final data = response.data;
    if (data is List<int>) return Uint8List.fromList(data);
    if (data is String) return Uint8List.fromList(utf8.encode(data));
    throw const QbtException(QbtErrorKind.parse, 'qBittorrent returned an empty torrent file.');
  }

  /// Streams `/torrents/downloadFile` directly to [destinationPath] instead of
  /// buffering the whole file in memory. Writes a `.part` sibling first and
  /// renames it into place on success; partial files are removed on failure.
  Future<void> downloadTorrentFileToFile(
    String hash,
    String file,
    String destinationPath, {
    void Function(int received, int? total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    await _ensureAuthenticated();
    var retried = false;
    while (true) {
      Response<ResponseBody> response;
      try {
        response = await _dio.request<ResponseBody>(
          '/torrents/downloadFile',
          queryParameters: {'hash': hash, 'file': file},
          cancelToken: cancelToken,
          options: Options(
            method: 'GET',
            headers: _headers(),
            responseType: ResponseType.stream,
            receiveTimeout: const Duration(minutes: 10),
          ),
        );
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) {
          throw const QbtException(QbtErrorKind.unknown, 'Download cancelled.');
        }
        throw _mapDioError(e);
      }
      final status = response.statusCode ?? 0;
      if (status >= 200 && status < 300) {
        final body = response.data;
        if (body == null) {
          throw const QbtException(QbtErrorKind.parse, 'qBittorrent returned an empty file.');
        }
        final total = int.tryParse(response.headers.value(Headers.contentLengthHeader) ?? '');
        await _streamBodyToFile(body.stream, destinationPath, total: total, onProgress: onProgress);
        return;
      }
      final raw = await _readErrorStream(response.data?.stream);
      if (!profile.useApiKey && !retried && (status == 401 || status == 403)) {
        final lower = raw.toLowerCase();
        if (!lower.contains('banned') && !lower.contains('too many failed')) {
          retried = true;
          _authenticated = false;
          _sessionCookie = null;
          await _ensureAuthenticated();
          continue;
        }
      }
      _throwForStatus(status, _parseErrorMessage(raw));
    }
  }

  Future<String> _readErrorStream(Stream<List<int>>? stream) async {
    if (stream == null) return '';
    final bytes = <int>[];
    var count = 0;
    const limit = 64 * 1024;
    await for (final chunk in stream) {
      final remaining = limit - count;
      if (remaining <= 0) break;
      final take = chunk.length <= remaining ? chunk : chunk.sublist(0, remaining);
      bytes.addAll(take);
      count += take.length;
      if (count >= limit) break;
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  Future<void> _streamBodyToFile(
    Stream<List<int>> stream,
    String destinationPath, {
    int? total,
    void Function(int received, int? total)? onProgress,
  }) async {
    final destination = File(destinationPath);
    final part = File('$destinationPath.part');
    RandomAccessFile? raf;
    try {
      await destination.parent.create(recursive: true);
      raf = await part.open(mode: FileMode.write);
      var received = 0;
      await for (final chunk in stream) {
        await raf.writeFrom(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await raf.close();
      raf = null;
      if (await destination.exists()) await destination.delete();
      await part.rename(destination.path);
    } catch (e) {
      try {
        await raf?.close();
      } catch (_) {}
      raf = null;
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      if (e is DioException) throw _mapDioError(e);
      rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // Torrent details
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> torrentProperties(String hash) async => _decodeMap(await _get('/torrents/properties', query: {'hash': hash}));

  Future<List<Map<String, dynamic>>> torrentFiles(String hash) async {
    return _decodeList(await _get('/torrents/files', query: {'hash': hash})).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<List<Map<String, dynamic>>> torrentTrackers(String hash) async {
    return _decodeList(await _get('/torrents/trackers', query: {'hash': hash})).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<List<String>> torrentWebSeeds(String hash) async {
    final list = _decodeList(await _get('/torrents/webseeds', query: {'hash': hash}));
    final result = <String>[];
    for (final item in list) {
      if (item is String) {
        result.add(item);
      } else if (item is Map) {
        final url = (item['url'] ?? item['name'] ?? '').toString();
        if (url.isNotEmpty) result.add(url);
      }
    }
    return result;
  }

  Future<List<int>> pieceStates(String hash) async {
    return _decodeList(await _get('/torrents/pieceStates', query: {'hash': hash})).map((e) => (e as num).toInt()).toList();
  }

  Future<List<int>> pieceAvailability(String hash) async {
    return _decodeList(await _get('/torrents/pieceAvailability', query: {'hash': hash})).map((e) => (e as num).toInt()).toList();
  }

  // ---------------------------------------------------------------------------
  // Adding torrents
  // ---------------------------------------------------------------------------

  Future<AddTorrentResult> addTorrent({
    List<String> urls = const [],
    List<({String name, Uint8List bytes})> files = const [],
    String? savePath,
    String? category,
    List<String> tags = const [],
    bool? stopped,
    bool sequentialDownload = false,
    bool firstLastPiecePriority = false,
    bool autoTmm = false,
    bool addToTopOfQueue = false,
    bool useAutoTmm = false,
    String? contentLayout,
  }) async {
    final fields = <String, dynamic>{
      if (urls.isNotEmpty) 'urls': urls.join('\n'),
      if (savePath != null && savePath.trim().isNotEmpty) 'savepath': savePath.trim(),
      if (category != null && category.isNotEmpty) 'category': category,
      if (tags.isNotEmpty) 'tags': tags.join(','),
      if (stopped != null) (_useStartStop ? 'stopped' : 'paused'): stopped,
      'sequentialDownload': sequentialDownload,
      'firstLastPiecePrio': firstLastPiecePriority,
      if (useAutoTmm) 'autoTMM': true,
      if (addToTopOfQueue) 'addToTopOfQueue': true,
      if (contentLayout != null && contentLayout.isNotEmpty) 'contentLayout': contentLayout,
    };
    final totalSubmitted = urls.where((u) => u.trim().isNotEmpty).length + files.length;
    if (totalSubmitted == 0) {
      throw const QbtException(QbtErrorKind.badRequest, 'Add at least one magnet link, URL or .torrent file.');
    }
    final formMap = <String, dynamic>{};
    fields.forEach((key, value) {
      formMap[key] = value is bool ? (value ? 'true' : 'false') : value.toString();
    });
    final Response<dynamic> response;
    if (files.isEmpty) {
      // Plain link/URL adds fit in a regular urlencoded form, which every
      // supported qBittorrent version accepts.
      response = await _send('POST', '/torrents/add', data: _encodeForm(formMap), contentType: Headers.formUrlEncodedContentType);
    } else {
      formMap['torrents'] = files.map((f) => MultipartFile.fromBytes(f.bytes, filename: f.name)).toList();
      response = await _send('POST', '/torrents/add', data: FormData.fromMap(formMap));
    }
    final status = response.statusCode ?? 0;
    final raw = _bodyText(response).trim();
    if (status == 409) {
      throw QbtException(QbtErrorKind.conflict, _errorMessage(response).isEmpty ? 'qBittorrent rejected the torrent.' : _errorMessage(response), statusCode: 409);
    }
    if (raw == 'Fails.' || raw == 'Fails') {
      throw const QbtException(QbtErrorKind.conflict, 'qBittorrent rejected the torrent. It may be invalid or already added.');
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final added = (decoded['success_count'] as num?)?.toInt() ?? 0;
        final pending = (decoded['pending_count'] as num?)?.toInt() ?? 0;
        final failed = (decoded['failure_count'] as num?)?.toInt() ?? 0;
        final ids = (decoded['added_torrent_ids'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
        return AddTorrentResult(added: added, pending: pending, failed: failed, ids: ids, message: raw);
      }
    } catch (_) {
      // Pre-5.2 servers return the plain string "Ok.".
    }
    if (status == 202) {
      return AddTorrentResult(pending: totalSubmitted, message: raw);
    }
    return AddTorrentResult(added: totalSubmitted, message: raw);
  }

  // ---------------------------------------------------------------------------
  // Categories
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> categories() async => _decodeMap(await _get('/torrents/categories'));

  Future<void> createCategory({
    required String name,
    required String savePath,
    double ratioLimit = -2,
    int seedingTimeLimit = -2,
    int inactiveSeedingTimeLimit = -2,
    String shareLimitsMode = 'Default',
    String shareLimitAction = 'Default',
    bool supportsLimits = false,
  }) async {
    await _post('/torrents/createCategory', {
      'category': name,
      'savePath': savePath,
      if (supportsLimits) ...{
        'ratioLimit': ratioLimit,
        'seedingTimeLimit': seedingTimeLimit,
        'inactiveSeedingTimeLimit': inactiveSeedingTimeLimit,
        'shareLimitsMode': shareLimitsMode,
        'shareLimitAction': shareLimitAction,
      },
    });
  }

  Future<void> editCategory({
    required String name,
    required String savePath,
    double? ratioLimit,
    int? seedingTimeLimit,
    int? inactiveSeedingTimeLimit,
    String? shareLimitsMode,
    String? shareLimitAction,
    bool supportsLimits = false,
  }) async {
    await _post('/torrents/editCategory', {
      'category': name,
      if (savePath.isNotEmpty) 'savePath': savePath,
      if (supportsLimits && ratioLimit != null) 'ratioLimit': ratioLimit,
      if (supportsLimits && seedingTimeLimit != null) 'seedingTimeLimit': seedingTimeLimit,
      if (supportsLimits && inactiveSeedingTimeLimit != null) 'inactiveSeedingTimeLimit': inactiveSeedingTimeLimit,
      if (supportsLimits && shareLimitsMode != null) 'shareLimitsMode': shareLimitsMode,
      if (supportsLimits && shareLimitAction != null) 'shareLimitAction': shareLimitAction,
    });
  }

  Future<void> removeCategories(List<String> categories) async {
    await _post('/torrents/removeCategories', {'categories': categories.join('\n')});
  }

  // ---------------------------------------------------------------------------
  // Logs
  // ---------------------------------------------------------------------------

  Future<List<Map<String, dynamic>>> mainLog({int lastKnownId = -1, Set<int> levels = const {1, 2, 4, 8}}) async {
    final list = _decodeList(await _get('/log/main', query: {
      'normal': levels.contains(1),
      'info': levels.contains(2),
      'warning': levels.contains(4),
      'critical': levels.contains(8),
      'last_known_id': lastKnownId,
    }));
    return list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<List<Map<String, dynamic>>> peerLog({int lastKnownId = -1}) async {
    final list = _decodeList(await _get('/log/peers', query: {'last_known_id': lastKnownId}));
    return list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  // ---------------------------------------------------------------------------
  // Search
  // ---------------------------------------------------------------------------

  Future<int> searchStart({required String pattern, String plugins = 'enabled', String category = 'all'}) async {
    final map = _decodeMap(await _post('/search/start', {'pattern': pattern, 'plugins': plugins, 'category': category}));
    return (map['id'] as num).toInt();
  }

  Future<void> searchStop(int id) async => _post('/search/stop', {'id': id});
  Future<void> searchDelete(int id) async => _post('/search/delete', {'id': id});

  Future<List<Map<String, dynamic>>> searchStatus({int? id}) async {
    final list = _decodeList(await _get('/search/status', query: {if (id != null) 'id': id}));
    return list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> searchResults(int id, {int limit = 500, int offset = 0}) async {
    return _decodeMap(await _get('/search/results', query: {'id': id, 'limit': limit, 'offset': offset}));
  }

  Future<List<Map<String, dynamic>>> searchPlugins() async {
    final list = _decodeList(await _get('/search/plugins'));
    return list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> searchInstallPlugin(String sources) async => _post('/search/installPlugin', {'sources': sources});
  Future<void> searchUninstallPlugin(List<String> names) async => _post('/search/uninstallPlugin', {'names': names.join('|')});
  Future<void> searchEnablePlugin(List<String> names, bool enable) async => _post('/search/enablePlugin', {'names': names.join('|'), 'enable': enable});
  Future<void> searchUpdatePlugins() async => _post('/search/updatePlugins');

  Future<void> searchDownloadTorrent({required String pluginName, required String torrentUrl}) async {
    await _post('/search/downloadTorrent', {'pluginName': pluginName, 'torrentUrl': torrentUrl});
  }

  // ---------------------------------------------------------------------------
  // RSS
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> rssItems({bool withData = true}) async {
    return _decodeMap(await _get('/rss/items', query: {'withData': withData}));
  }

  Future<void> rssAddFolder(String path) async => _post('/rss/addFolder', {'path': path});
  Future<void> rssAddFeed(String url, String path) async => _post('/rss/addFeed', {'url': url, 'path': path});
  Future<void> rssSetFeedUrl(String path, String url) async => _post('/rss/setFeedURL', {'path': path, 'url': url});
  Future<void> rssSetFeedRefreshInterval(String path, int seconds) async => _post('/rss/setFeedRefreshInterval', {'path': path, 'refreshInterval': seconds});
  Future<void> rssRemoveItem(String path) async => _post('/rss/removeItem', {'path': path});
  Future<void> rssMoveItem(String itemPath, String destPath) async => _post('/rss/moveItem', {'itemPath': itemPath, 'destPath': destPath});
  Future<void> rssMarkAsRead(String itemPath, {String? articleId}) async => _post('/rss/markAsRead', {'itemPath': itemPath, if (articleId != null) 'articleId': articleId});
  Future<void> rssRefreshItem(String itemPath) async => _post('/rss/refreshItem', {'itemPath': itemPath});

  Future<Map<String, dynamic>> rssRules() async => _decodeMap(await _get('/rss/rules'));
  Future<void> rssSetRule(String ruleName, Map<String, dynamic> ruleDef) async => _post('/rss/setRule', {'ruleName': ruleName, 'ruleDef': jsonEncode(ruleDef)});
  Future<void> rssRemoveRule(String ruleName) async => _post('/rss/removeRule', {'ruleName': ruleName});
  Future<void> rssRenameRule(String ruleName, String newRuleName) async => _post('/rss/renameRule', {'ruleName': ruleName, 'newRuleName': newRuleName});
  Future<void> rssCloneRule(String sourceName, String cloneName) async => _post('/rss/cloneRule', {'sourceName': sourceName, 'cloneName': cloneName});

  Future<Map<String, dynamic>> rssMatchingArticles(String ruleName) async {
    return _decodeMap(await _get('/rss/matchingArticles', query: {'ruleName': ruleName}));
  }

  // ---------------------------------------------------------------------------
  // Torrent creator
  // ---------------------------------------------------------------------------

  Future<String> creatorAddTask(Map<String, dynamic> params) async {
    final map = _decodeMap(await _post('/torrentcreator/addTask', params));
    return (map['taskID'] ?? '').toString();
  }

  Future<List<Map<String, dynamic>>> creatorStatus({String? taskId}) async {
    final list = _decodeList(await _get('/torrentcreator/status', query: {if (taskId != null && taskId.isNotEmpty) 'taskID': taskId}));
    return list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Uint8List> creatorTorrentFile(String taskId) async {
    final response = await _get('/torrentcreator/torrentFile', query: {'taskID': taskId}, responseType: ResponseType.bytes);
    final data = response.data;
    if (data is List<int>) return Uint8List.fromList(data);
    throw const QbtException(QbtErrorKind.parse, 'qBittorrent returned an empty torrent file.');
  }

  Future<void> creatorDeleteTask(String taskId) async => _post('/torrentcreator/deleteTask', {'taskID': taskId});
}
