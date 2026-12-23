import 'dart:math';

String newId() {
  final rnd = Random.secure();
  final suffix = List.generate(6, (_) => rnd.nextInt(36).toRadixString(36)).join();
  return '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-$suffix';
}

/// Non-secret connection metadata. Passwords and API keys live in the OS
/// keychain and are never serialized here.
class Profile {
  const Profile({
    required this.id,
    required this.name,
    required this.baseUrl,
    this.username = '',
    this.useApiKey = false,
    this.allowBadCert = false,
    this.certFingerprint,
  });

  final String id;
  final String name;
  final String baseUrl;
  final String username;
  final bool useApiKey;
  final bool allowBadCert;

  /// Optional SHA-256 fingerprint of the server certificate (lowercase hex).
  final String? certFingerprint;

  Profile copyWith({
    String? name,
    String? baseUrl,
    String? username,
    bool? useApiKey,
    bool? allowBadCert,
    String? certFingerprint,
    bool clearFingerprint = false,
  }) {
    return Profile(
      id: id,
      name: name ?? this.name,
      baseUrl: baseUrl ?? this.baseUrl,
      username: username ?? this.username,
      useApiKey: useApiKey ?? this.useApiKey,
      allowBadCert: allowBadCert ?? this.allowBadCert,
      certFingerprint: clearFingerprint ? null : (certFingerprint ?? this.certFingerprint),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'baseUrl': baseUrl,
        'username': username,
        'useApiKey': useApiKey,
        'allowBadCert': allowBadCert,
        if (certFingerprint != null) 'certFingerprint': certFingerprint,
      };

  factory Profile.fromJson(Map<String, dynamic> json) => Profile(
        id: (json['id'] ?? newId()).toString(),
        name: (json['name'] ?? 'qBittorrent').toString(),
        baseUrl: normalizeBaseUrl((json['baseUrl'] ?? 'http://localhost:8080').toString()),
        username: (json['username'] ?? '').toString(),
        useApiKey: json['useApiKey'] == true,
        allowBadCert: json['allowBadCert'] == true,
        certFingerprint: json['certFingerprint'] as String?,
      );

  String get hostLabel {
    final uri = Uri.tryParse(baseUrl);
    if (uri == null) return baseUrl;
    final port = uri.hasPort ? ':${uri.port}' : '';
    final path = uri.path.isEmpty || uri.path == '/' ? '' : uri.path;
    return '${uri.host}$port$path';
  }

  /// Normalizes a user-entered URL. If no scheme is provided `http://` is
  /// assumed. Trailing slashes and an accidental `/api/v2` suffix are removed.
  static String normalizeBaseUrl(String input) {
    var value = input.trim();
    if (value.isEmpty) return value;
    if (!value.contains('://')) value = 'http://$value';
    final uri = Uri.tryParse(value);
    if (uri == null || uri.host.isEmpty || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return value;
    }
    var path = uri.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    if (path.endsWith('/api/v2')) {
      path = path.substring(0, path.length - '/api/v2'.length);
    }
    return Uri(
      scheme: uri.scheme,
      userInfo: uri.userInfo,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: path,
    ).toString();
  }

  static String? validateUrl(String input) {
    final value = normalizeBaseUrl(input);
    if (value.isEmpty) return 'Enter the qBittorrent WebUI address';
    final uri = Uri.tryParse(value);
    if (uri == null || uri.host.isEmpty) return 'That does not look like a valid address';
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      return 'Only http:// and https:// addresses are supported';
    }
    if (uri.userInfo.isNotEmpty) {
      return 'Remove credentials from the address and use the username and password fields';
    }
    return null;
  }
}

class SecretBundle {
  const SecretBundle({this.password = '', this.apiKey = ''});
  final String password;
  final String apiKey;
}
